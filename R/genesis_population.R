# Site-specific, event-year county population density; no nearest-county fallback.
assign_county_population <- function(sites,counties,population,geography_year) {
  stopifnot(!anyDuplicated(sites$site_id),!anyDuplicated(counties$county_fips),
    !anyDuplicated(population[c("county_fips","year")]),
    all(is.finite(counties$land_area_km2) & counties$land_area_km2>0))
  points <- sf::st_as_sf(sites,coords=c("lon","lat"),crs=4326,remove=FALSE)
  points <- sf::st_transform(points,sf::st_crs(counties))
  hits <- sf::st_intersects(points,counties)
  if(any(lengths(hits)==0L)) stop("Sites outside county boundaries: ",
    paste(head(sites$site_id[lengths(hits)==0L]),collapse=", "))
  # A point exactly on a shared border can belong to two polygons. Record the
  # ambiguity, choosing the lowest FIPS deterministically, independent of row order.
  j <- vapply(hits,function(h) h[order(counties$county_fips[h])][1],integer(1))
  county <- counties$county_fips[j]
  key <- paste(population$county_fips,population$year)
  match_year <- match(paste(county,sites$year),key)
  match_2000 <- match(paste(county,2000L),key)
  if(anyNA(match_year) || anyNA(match_2000)) stop("Missing county/year population; no imputation is allowed")
  if(any(population$reference_date[match_year]!=paste0(sites$year,"-07-01"))) stop("Wrong population reference dates")
  pop <- population$population[match_year]
  density <- pop/counties$land_area_km2[j]
  if(any(!is.finite(density) | density<0)) stop("Invalid county population density")
  data.frame(site_id=sites$site_id,year=sites$year,county_fips=county,
    county_name=counties$county_name[j],county_geography_year=geography_year,
    county_matches=lengths(hits),county_population=pop,
    population_reference_date=population$reference_date[match_year],
    population_series=population$estimate_series[match_year],
    population_source_url=population$source_url[match_year],
    county_land_area_km2=counties$land_area_km2[j],population_density_km2=density,
    log2_population_annual=log2(density+1),
    log2_population_county2000=log2(population$population[match_2000]/counties$land_area_km2[j]+1))
}

use_annual_population <- function(x,population) {
  if(anyDuplicated(population$site_id)) stop("Duplicate site population covariates")
  j <- match(x$site_id,population$site_id)
  if(anyNA(j) || any(x$year!=population$year[j])) stop("Site/year population cache mismatch")
  x$log2_population_gpw2000 <- x$log2_population
  extra <- setdiff(names(population),c("site_id","year"))
  x[extra] <- population[j,extra,drop=FALSE]
  x$log2_population <- x$log2_population_annual
  x
}
