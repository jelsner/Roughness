library(testthat)
source(if(file.exists("R/genesis_population.R")) "R/genesis_population.R" else "../R/genesis_population.R")

population_fixture <- function() {
  square <- function(left,right) sf::st_polygon(list(rbind(c(left,37),c(right,37),
    c(right,39),c(left,39),c(left,37))))
  counties <- sf::st_sf(county_fips=c("20001","20003"),county_name=c("West","East"),
    land_area_km2=c(100,200),geometry=sf::st_sfc(square(-101,-100),square(-100,-99),crs=4326))
  counties <- sf::st_transform(counties,3857)
  population <- data.frame(county_fips=rep(c("20001","20003"),each=2),year=rep(c(2000,2001),2),
    population=c(100,200,400,800),reference_date=rep(c("2000-07-01","2001-07-01"),2),
    estimate_series="test",source_url="fixture")
  sites <- data.frame(site_id=c("start","reference","next-year"),
    year=c(2001,2001,2000),lon=c(-100.5,-99.5,-100.5),lat=38)
  list(counties=counties,population=population,sites=sites)
}

test_that("each site uses its own county and event year, with land-area density", {
  f <- population_fixture()
  x <- assign_county_population(f$sites,f$counties,f$population,2010)
  expect_identical(x$county_fips,c("20001","20003","20001"))
  expect_equal(x$county_population,c(200,800,100))
  expect_equal(x$population_density_km2,c(2,4,1))
  expect_equal(x$log2_population_annual,log2(c(3,5,2)))
  expect_equal(x$log2_population_county2000,log2(c(2,3,2)))
  expect_equal(x$population_reference_date,c("2001-07-01","2001-07-01","2000-07-01"))
  expect_true(all(x$county_geography_year==2010))
})

test_that("shared borders are flagged and deterministic, with no nearest fallback", {
  f <- population_fixture()
  f$sites$lon[1] <- -100
  x <- assign_county_population(f$sites,f$counties,f$population,2010)
  expect_equal(x$county_matches[1],2L)
  expect_equal(x$county_fips[1],"20001")
  y <- assign_county_population(f$sites,f$counties[2:1,],f$population,2010)
  expect_identical(x$county_fips,y$county_fips)
  f$sites$lon[1] <- -103
  expect_error(assign_county_population(f$sites,f$counties,f$population,2010),"outside county")
})

test_that("missing county years and duplicate inputs fail instead of imputing", {
  f <- population_fixture()
  expect_error(assign_county_population(f$sites,f$counties,f$population[-2,],2010),"Missing county/year")
  expect_error(assign_county_population(f$sites,f$counties,rbind(f$population,f$population[1,]),2010))
  f$population$reference_date[2] <- "2001-04-01"
  expect_error(assign_county_population(f$sites,f$counties,f$population,2010),"Wrong population reference")
})

test_that("annual control replaces GPW while preserving site order and legacy values", {
  f <- population_fixture()
  annual <- assign_county_population(f$sites,f$counties,f$population,2010)
  x <- data.frame(site_id=f$sites$site_id,year=f$sites$year,log2_population=c(9,8,7))
  z <- use_annual_population(x,annual[3:1,])
  expect_identical(z$site_id,x$site_id)
  expect_equal(z$log2_population,log2(c(3,5,2)))
  expect_equal(z$log2_population_gpw2000,c(9,8,7))
  expect_error(use_annual_population(x,annual[-1,]),"cache mismatch")
  annual$year[1] <- 1999
  expect_error(use_annual_population(x,annual),"cache mismatch")
})
