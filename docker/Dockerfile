# The ledgr-bench environment: R 4.6.1, a compiler, ledgr's dependencies and
# the peers. ledgr itself is not in the image; it is built at run time from
# the commit a run names.
FROM rocker/r-ver:4.6.1@sha256:780bc87219250a6dfffef6c812999731986fd94d8d5f7e572d1157c923d1b4bb
# R packages: from the base image's dated CRAN snapshot, with the exceptions
# install.R names, each checked against packages.lock.csv.
COPY install.R packages.lock.csv /opt/ledgr-bench/
RUN Rscript /opt/ledgr-bench/install.R
# Python peers: uv, pinned by digest, installs one environment per peer from
# that peer's hash-locked requirements file.
COPY --from=ghcr.io/astral-sh/uv@sha256:63f073253f2826c7776cfd6072c08003422c4ada0ed87c7edc734ad2358f2c7f /uv /usr/local/bin/uv
COPY python/ /opt/ledgr-bench/python-envs/
RUN sh /opt/ledgr-bench/python-envs/install.sh
