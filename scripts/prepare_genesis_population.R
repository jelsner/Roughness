# Run after the county downloader and original genesis site preparation.
source("R/genesis.R")
source("R/genesis_population.R")
options(timeout=600)
root <- "data/processed/genesis"
writeLines("Population preparation in progress",file.path(root,"POPULATION_PREPARING"))
cache <- "data/raw/genesis/population"
dir.create(cache,recursive=TRUE,showWarnings=FALSE)
sites <- readr::read_csv(file.path(root,"sites.csv.gz"),show_col_types=FALSE)
tracks <- readr::read_csv(file.path(root,"tracks.csv.gz"),show_col_types=FALSE)
args <- commandArgs(trailingOnly=TRUE)
pop_file <- if(length(args)) args[[1]] else "outputs/county-population/us_county_population_1970_latest.csv"
if(!file.exists(pop_file)) stop("Run Rscript scripts/download_county_population.R first")
population <- readr::read_csv(pop_file,show_col_types=FALSE,
  col_types=readr::cols(county_fips="c",state_fips="c",county_code="c"))
stopifnot(all(sites$year %in% population$year))
manifest <- list()
record_input <- function(path,url) {
  manifest[[length(manifest)+1L]] <<- data.frame(path=path,source_url=url,
    md5=unname(tools::md5sum(path)))
}
record_input(pop_file,"Local Census compilation; row-level source URLs retained in population_covariates.csv.gz")
record_input(file.path(root,"sites.csv.gz"),"Prepared site coordinates and event years")
fetch <- function(url) {
  path <- file.path(cache,basename(url))
  if(!file.exists(path)) {
    message("Downloading ",basename(url))
    tmp <- paste0(path,".part")
    download.file(url,tmp,mode="wb",quiet=TRUE)
    utils::unzip(tmp,list=TRUE) # reject a truncated archive before caching
    if(!file.rename(tmp,path)) stop("Cannot save ",path)
  }
  record_input(path,url)
  path
}
read_counties <- function(path,year) {
  folder <- sub("[.]zip$","",path)
  if(!dir.exists(folder)) utils::unzip(path,exdir=folder)
  county <- sf::st_read(list.files(folder,pattern="[.]shp$",full.names=TRUE),quiet=TRUE)
  suffix <- if(year==2010) "10" else ""
  county <- county[as.integer(county[[paste0("STATEFP",suffix)]]) %in% states,]
  county$county_fips <- county[[paste0("GEOID",suffix)]]
  county$county_name <- county[[paste0("NAME",suffix)]]
  county$land_area_km2 <- as.numeric(county[[paste0("ALAND",suffix)]])/1e6
  county <- county[c("county_fips","county_name","land_area_km2")]
  sf::st_make_valid(sf::st_transform(county,genesis_crs))
}
# States containing starts; all endpoints/references must also be covered or this
# script stops. Add states here if a future design includes farther-away endpoints.
states <- sort(unique(tracks$stf))
by_era <- list()
for(era in c(2010L,2020L,2025L)) {
  if(era==2010L) {
    counties <- do.call(rbind,lapply(states,function(st) read_counties(fetch(paste0(
      "https://www2.census.gov/geo/tiger/TIGER2010/COUNTY/2010/tl_2010_",
      sprintf("%02d",st),"_county10.zip")),era)))
    selected <- sites$year<2010
  } else {
    url <- paste0("https://www2.census.gov/geo/tiger/TIGER",era,"/COUNTY/tl_",era,"_us_county.zip")
    counties <- read_counties(fetch(url),era)
    selected <- if(era==2020L) sites$year>=2010 & sites$year<2020 else sites$year>=2020
  }
  message("Matching ",sum(selected)," sites to TIGER ",era," counties and event-year populations")
  by_era[[as.character(era)]] <- assign_county_population(sites[selected,],counties,population,era)
}
covariates <- dplyr::bind_rows(by_era)
covariates <- covariates[match(sites$site_id,covariates$site_id),]
stopifnot(identical(covariates$site_id,sites$site_id),!anyNA(covariates))
readr::write_csv(covariates,file.path(root,"population_covariates.csv.gz"))
record_input(file.path(root,"population_covariates.csv.gz"),"Derived event-year county density covariates")
readr::write_csv(dplyr::bind_rows(manifest),file.path(root,"population_manifest.csv"))
audit <- dplyr::count(covariates,year,county_geography_year,name="sites")
readr::write_csv(audit,file.path(root,"population_audit.csv"))
unlink(file.path(root,"POPULATION_PREPARING"))
message("Prepared annual county density for ",nrow(covariates)," sites; ",
  sum(covariates$county_matches>1L)," shared-border assignments recorded.")
