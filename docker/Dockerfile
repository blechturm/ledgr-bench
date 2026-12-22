# The ledgr-bench environment: R 4.6.1, a compiler, PMwR and ledgr's
# dependencies. Packages come from the base image's dated CRAN snapshot and
# are checked against packages.lock.csv. ledgr itself is not in the image; it
# is built at run time from the commit a run names.
FROM rocker/r-ver:4.6.1@sha256:780bc87219250a6dfffef6c812999731986fd94d8d5f7e572d1157c923d1b4bb
COPY install.R packages.lock.csv /opt/ledgr-bench/
RUN Rscript /opt/ledgr-bench/install.R
