FROM rocker/r-ver:4.4.0

# System dependencies for sf
RUN apt-get update && apt-get install -y --no-install-recommends \
    libgdal-dev \
    libgeos-dev \
    libproj-dev \
    libudunits2-dev \
    libssl-dev \
    libcurl4-openssl-dev \
    && rm -rf /var/lib/apt/lists/*

# Install R packages
RUN install2.r --error --skipinstalled \
    tidyverse \
    sf \
    httr2 \
    dataRetrieval \
    lubridate \
    glue

# Copy R code
WORKDIR /app
COPY R/ R/

ENTRYPOINT ["Rscript", "R/main.R"]
CMD ["update"]
