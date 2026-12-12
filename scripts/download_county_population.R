#!/usr/bin/env Rscript
# Annual July 1 resident population: US counties and county equivalents, 1970+.
# Requires readr: install.packages("readr"). No Census API key is needed.
#
# From the project directory:
#   Rscript scripts/download_county_population.R
#   Rscript scripts/download_county_population.R --vintage=2025 --refresh
#   Rscript scripts/download_county_population.R --output=/path/population.csv
# Or source this file and call retrieve_county_population(...).
#
# Sources (official Census intercensal estimates, then latest postcensal vintage):
# https://www.census.gov/data/datasets/time-series/demo/popest/1970s-county.html
# https://www.census.gov/data/datasets/time-series/demo/popest/1980s-county.html
# https://www.census.gov/data/datasets/time-series/demo/popest/intercensal-1990-2000-state-and-county-characteristics.html
# https://www.census.gov/data/datasets/time-series/demo/popest/intercensal-2000-2010-counties.html
# https://www.census.gov/data/datasets/time-series/demo/popest/intercensal-2010-2020-counties-detail.html
# https://www.census.gov/data/datasets/time-series/demo/popest/2020s-counties-total.html
#
# Geography is AS PUBLISHED within each source series, NOT harmonized to fixed
# boundaries. County creation, consolidation, renaming, FIPS changes, and the
# Connecticut planning-region change can cause breaks between series. Do not
# interpret a changing county roster as missing population to interpolate.
# Includes the 50 states and DC; excludes Puerto Rico and other territories.
# Historical demographic cells are summed only across mutually exclusive groups.

retrieve_county_population <- function(
    output="outputs/county-population/us_county_population_1970_latest.csv",
    cache_dir="data/raw/county-population", vintage=NULL, refresh=FALSE) {
  if(length(output)!=1L || is.na(output) || !grepl("[.]csv$",output)) stop("Output must end in .csv")
  if(!requireNamespace("readr",quietly=TRUE)) stop('Install readr first: install.packages("readr")')
  old_options <- options(timeout=max(300,getOption("timeout")))
  on.exit(options(old_options),add=TRUE)
  dir.create(cache_dir,recursive=TRUE,showWarnings=FALSE)
  dir.create(dirname(output),recursive=TRUE,showWarnings=FALSE)
  base <- "https://www2.census.gov/programs-surveys/popest"
  states <- sprintf("%02d",c(1:2,4:6,8:13,15:42,44:51,53:56))
  manifest <- list()

  fetch <- function(url,force=refresh) {
    path <- file.path(cache_dir,basename(url))
    if(force || !file.exists(path)) {
      message("Downloading ",basename(url))
      partial <- paste0(path,".part")
      on.exit(unlink(partial),add=TRUE)
      status <- utils::download.file(url,partial,mode="wb",method="libcurl",quiet=TRUE)
      if(status!=0L || !file.exists(partial) || file.info(partial)$size==0) stop("Download failed: ",url)
      header <- readChar(partial,min(200,file.info(partial)$size),useBytes=TRUE)
      if(grepl("<!doctype html|<html",header,ignore.case=TRUE)) stop("Received HTML instead of data: ",url)
      if(!file.copy(partial,path,overwrite=TRUE)) stop("Cannot save ",path)
    }
    manifest[[url]] <<- data.frame(source_url=url,cached_file=normalizePath(path),
      bytes=file.info(path)$size,md5=unname(tools::md5sum(path)),
      downloaded_utc=format(file.info(path)$mtime,tz="UTC",usetz=TRUE))
    path
  }
  read_csv_checked <- function(path,...) {
    x <- readr::read_csv(path,...,show_col_types=FALSE,progress=FALSE,
      locale=readr::locale(encoding="Windows-1252"))
    if(nrow(readr::problems(x))) stop("CSV parsing problems in ",path)
    x
  }
  fips <- function(state,county) sprintf("%02d%03d",as.integer(state),as.integer(county))
  finish <- function(code,year,population,series,url) {
    code <- sprintf("%05d",as.integer(code))
    x <- data.frame(county_fips=code,state_fips=substr(code,1,2),
      county_code=substr(code,3,5),year=as.integer(year),population=as.numeric(population),
      reference_date=paste0(year,"-07-01"),estimate_series=series,source_url=url)
    x <- x[x$state_fips %in% states & x$county_code!="000",]
    if(!nrow(x) || anyNA(x) || any(!is.finite(x$population)) ||
       any(x$population<0 | x$population!=round(x$population)) ||
       anyDuplicated(x[c("county_fips","year")])) stop("Invalid or duplicate county-year estimates: ",series)
    x
  }
  # Sum demographic cells after checking for missing/duplicated partitions.
  sum_cells <- function(x,keys,groups,expected) {
    if(anyNA(x) || anyDuplicated(x[c(keys,groups)]) ||
       any(table(interaction(x[keys],drop=TRUE))!=expected)) stop("Incomplete demographic partitions")
    stats::aggregate(x$population,x[keys],sum)
  }

  release_page <- "https://www.census.gov/data/datasets/time-series/demo/popest/2020s-counties-total.html"
  if(is.null(vintage)) {
    # Check the live release page on EVERY run; do not silently stop at a stale vintage.
    page_file <- file.path(cache_dir,"latest_county_release.html")
    utils::download.file(release_page,page_file,mode="wb",method="libcurl",quiet=TRUE)
    page <- paste(readLines(page_file,warn=FALSE),collapse="\n")
    pattern <- "https://www2[.]census[.]gov/programs-surveys/popest/datasets/2020-20[0-9]{2}/counties/totals/co-est20[0-9]{2}-alldata[.]csv"
    urls <- unique(regmatches(page,gregexpr(pattern,page,perl=TRUE))[[1]])
    if(!length(urls)) stop("Cannot find the latest county release. Inspect ",release_page,
                           " and specify --vintage=YYYY explicitly.")
    vintage <- max(as.integer(sub(".*co-est([0-9]{4})-alldata[.]csv","\\1",urls)))
  }
  if(length(vintage)!=1L || is.na(vintage) || vintage!=as.integer(vintage) ||
     vintage<2020 || vintage>as.integer(format(Sys.Date(),"%Y"))) stop("Invalid Census vintage")
  vintage <- as.integer(vintage)
  message("Building July 1 county estimates, 1970–",vintage)
  pieces <- list()

  # 1970–1979: six race/sex cells, each with 18 non-overlapping age groups.
  url <- paste0(base,"/tables/1900-1980/counties/asrh/co-asr-7079.csv")
  x <- read_csv_checked(fetch(url),col_names=c("year","fips","race_sex",paste0("age",1:18)),
    col_types=paste0("ici",strrep("d",18)))
  stopifnot(all(x$year %in% 1970:1979),all(x$race_sex %in% 1:6))
  x$population <- rowSums(as.matrix(x[paste0("age",1:18)]))
  a <- sum_cells(as.data.frame(x),c("fips","year"),"race_sex",6L)
  pieces[["1970s"]] <- finish(a$fips,a$year,a$x,"intercensal_1970_1979",url)

  # 1980–1989: the revised May 2009 CSV tables have five preamble lines.
  for(year in 1980:1989) {
    url <- paste0(base,"/tables/1980-1990/counties/asrh/pe-02-",year,".csv")
    x <- read_csv_checked(fetch(url),skip=5,col_types=paste0("icc",strrep("d",18)))
    stopifnot(ncol(x)==21L)
    names(x) <- c("year","fips","race_sex",paste0("age",1:18))
    x <- x[!is.na(x$year),]
    stopifnot(all(x$year==year),setequal(x$race_sex,c("White male","White female",
      "Black male","Black female","Other races male","Other races female")))
    x$population <- rowSums(as.matrix(x[paste0("age",1:18)]))
    a <- sum_cells(as.data.frame(x),c("fips","year"),"race_sex",6L)
    pieces[[as.character(year)]] <- finish(a$fips,a$year,a$x,"intercensal_1980_1989",url)
  }

  # 1990–1999: whitespace-delimited cells, 19 ages x 8 race/sex x 2 origins.
  for(year in 1990:1999) {
    url <- paste0(base,"/tables/1990-2000/intercensal/st-co/stch-icen",year,".txt")
    path <- fetch(url)
    message("Summing demographic cells for ",year)
    x <- readr::read_table(path,col_names=c("year","fips","age","race_sex","origin","population"),
      col_types="iciiid",progress=FALSE)
    if(nrow(readr::problems(x))) stop("Text parsing problems in ",path)
    stopifnot(all(x$year==year-1900),all(x$age %in% 0:18),
              all(x$race_sex %in% 1:8),all(x$origin %in% 1:2))
    a <- sum_cells(as.data.frame(x),"fips",c("age","race_sex","origin"),304L)
    pieces[[as.character(year)]] <- finish(a$fips,year,a$x,"intercensal_1990_1999",url)
  }

  # 2000–2009: choose the July estimates, not census counts or April bases.
  url <- paste0(base,"/datasets/2000-2010/intercensal/county/co-est00int-tot.csv")
  x <- read_csv_checked(fetch(url),col_types=readr::cols(.default=readr::col_character()))
  x <- x[as.integer(x$SUMLEV)==50L,]
  for(year in 2000:2009) {
    column <- paste0("POPESTIMATE",year)
    if(!column %in% names(x)) stop("Missing ",column)
    pieces[[as.character(year)]] <- finish(fips(x$STATE,x$COUNTY),year,
      as.numeric(x[[column]]),"intercensal_2000_2009",url)
  }

  # 2010–2019: YEAR=1 is the April base; 2:11 are July 2010:2019.
  url <- paste0(base,"/datasets/2010-2020/intercensal/county/asrh/cc-est2020int-agesex-all.csv")
  x <- read_csv_checked(fetch(url),col_types=readr::cols(.default=readr::col_character()))
  x <- x[as.integer(x$SUMLEV)==50L & as.integer(x$YEAR) %in% 2:11,]
  pieces[["2010s"]] <- finish(fips(x$STATE,x$COUNTY),as.integer(x$YEAR)+2008L,
    as.numeric(x$POPESTIMATE),"intercensal_2010_2019",url)

  # 2020 onwards: use one completed vintage for the ENTIRE current decade.
  url <- paste0(base,"/datasets/2020-",vintage,"/counties/totals/co-est",vintage,"-alldata.csv")
  x <- read_csv_checked(fetch(url),col_types=readr::cols(.default=readr::col_character()))
  x <- x[as.integer(x$SUMLEV)==50L,]
  for(year in 2020:vintage) {
    column <- paste0("POPESTIMATE",year)
    if(!column %in% names(x)) stop("Missing ",column)
    pieces[[as.character(year)]] <- finish(fips(x$STATE,x$COUNTY),year,
      as.numeric(x[[column]]),paste0("postcensal_vintage_",vintage),url)
  }

  result <- do.call(rbind,pieces)
  rownames(result) <- NULL
  result <- result[order(result$county_fips,result$year),]
  stopifnot(!anyDuplicated(result[c("county_fips","year")]),setequal(result$year,1970:vintage),
            all(grepl("^[0-9]{5}$",result$county_fips)))
  # Every calendar year must cover all 50 states plus DC; county counts can vary.
  coverage <- table(result$year,result$state_fips)
  if(ncol(coverage)!=51L || any(coverage==0)) stop("Incomplete state/year coverage")
  summary <- stats::aggregate(result$population,list(year=result$year),sum)
  names(summary)[2] <- "population_sum"
  summary$counties <- as.integer(table(factor(result$year,levels=summary$year)))
  readr::write_csv(result,output)
  readr::write_csv(do.call(rbind,unname(manifest)),sub("[.]csv$","_sources.csv",output))
  readr::write_csv(summary,sub("[.]csv$","_year_summary.csv",output))
  notes <- c("US counties and county equivalents: annual July 1 resident population.",
    paste("Years: 1970 through",vintage),"Geography: 50 states and DC; territories excluded.",
    "County FIPS codes are five-character strings: preserve leading zeros when importing.",
    "No interpolation or extrapolation; no fixed-boundary harmonization.",
    "Published geographic definitions vary across source series; a county can appear or disappear.",
    "Connecticut planning regions replace its eight legacy counties in current vintages.",
    "Different decades are separate intercensal series; 2020+ uses a single postcensal vintage.",
    "Methods/base revisions and boundary changes can cause breaks at series transitions.",
    "Do not interpret this compilation as one constant-geography, single-vintage time series.",
    "1970s/1980s: sum six mutually exclusive race/sex groups over all 18 age groups.",
    "1990s: sum 19 ages x eight race/sex groups x two Hispanic-origin groups.",
    "2010s: select YEAR codes 2 through 11; exclude April bases/census counts.",
    paste("Latest release page:",release_page),
    "Read in R: readr::read_csv(path, col_types=readr::cols(county_fips='c', state_fips='c', county_code='c'))")
  writeLines(notes,sub("[.]csv$","_notes.txt",output))
  message("Saved ",format(nrow(result),big.mark=",")," county-year records (1970–",vintage,
          ") to ",normalizePath(output))
  invisible(result)
}

if(sys.nframe()==0L) {
  args <- commandArgs(trailingOnly=TRUE)
  if("--help" %in% args) {
    cat("Rscript scripts/download_county_population.R [--output=FILE.csv] [--cache=DIR] [--vintage=YYYY] [--refresh]\n")
  } else {
    allowed <- grepl("^--(output=.+[.]csv|cache=.+|vintage=[0-9]{4}|refresh)$",args)
    if(any(!allowed)) stop("Unknown argument(s): ",paste(args[!allowed],collapse=" "),"; use --help")
    value <- function(key,default) {
      a <- args[startsWith(args,paste0("--",key,"="))]
      if(length(a)>1L) stop("Repeated argument: ",key)
      if(length(a)) sub(paste0("^--",key,"="),"",a) else default
    }
    retrieve_county_population(output=value("output","outputs/county-population/us_county_population_1970_latest.csv"),
      cache_dir=value("cache","data/raw/county-population"),
      vintage=if(any(startsWith(args,"--vintage="))) as.integer(value("vintage",NULL)) else NULL,
      refresh="--refresh" %in% args)
  }
}
