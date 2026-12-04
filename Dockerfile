# The image the models run in: ghcr.io/ltreb-reservoirs/vera4cast-models-v2 (built by
# .github/workflows/image.yml). R with the forecasting packages, and Python with the challenge
# tools (the check and the upload) and, for Chronos, CPU PyTorch and the pretrained model.
FROM rocker/tidyverse:4.4.2

# The version of challenge-ci whose tools (R and Python) are used. Change it when the challenge
# moves to a new engine release (the challenge's checks are the engine's). The image workflow passes
# ENGINE_SHA, the commit ENGINE_REF points to now: a tag moved to a new commit then changes the
# layers that install the tools (the build cache would otherwise keep the old ones). Without it,
# ENGINE_REF is installed as named.
ARG ENGINE_REF=v0.2.0-rc.6

RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 python3-venv python3-pip libpython3-dev git \
 && rm -rf /var/lib/apt/lists/*

# R packages. GitHub packages are installed with install_git (a clone), not install_github (GitHub's
# API, which refuses unauthenticated requests from busy runners: "HTTP error 403").
# prophet comes as a binary (Posit Package Manager) so Stan is not compiled. rEDM is
# pinned to the 1.x API the model was written for.
# The participants' models (participants.yaml) add arrow, zoo, RcppRoll, modelr, randomForest,
# ranger, rLakeAnalyzer, ellmer and glue. The image's CRAN is a snapshot from the R release
# (early 2025), whose ellmer predates chat_google_gemini(), so ellmer is updated from the current
# Posit Package Manager, with the newer versions of its dependencies it needs.
RUN install2.r --error --skipinstalled remotes fable fabletools feasts tsibble imputeTS prophet \
      urca distributional nanoparquet reticulate yaml withr \
      arrow zoo RcppRoll modelr randomForest ranger rLakeAnalyzer ellmer glue \
 && Rscript -e 'remotes::install_cran("ellmer", repos = "https://packagemanager.posit.co/cran/__linux__/noble/latest", upgrade = "always"); stopifnot(exists("chat_google_gemini", asNamespace("ellmer")))' \
 && Rscript -e 'remotes::install_version("rEDM", version = "1.15.4", upgrade = "never")' \
 && Rscript -e 'remotes::install_git("https://github.com/FLARE-forecast/RopenMeteo", upgrade = "never")'

# Python (with libpython, which reticulate loads): the challenge tools (with the weather reader the
# participants' models use), and Chronos on CPU PyTorch, with the models (Chronos-Bolt and Chronos-2;
# chronos_model in models.yaml) downloaded now so a run
# does not depend on Hugging Face being reachable.
ENV VIRTUAL_ENV=/opt/venv
RUN python3 -m venv $VIRTUAL_ENV
ENV PATH="$VIRTUAL_ENV/bin:$PATH" PYTHON=/opt/venv/bin/python RETICULATE_PYTHON=/opt/venv/bin/python
RUN pip install --no-cache-dir torch --index-url https://download.pytorch.org/whl/cpu \
 && pip install --no-cache-dir numpy "chronos-forecasting>=2.0" \
 && python -c "from chronos import BaseChronosPipeline; [BaseChronosPipeline.from_pretrained(m, device_map='cpu') for m in ('amazon/chronos-bolt-small', 'amazon/chronos-2')]"

# The challenge tools, R and Python, last: a new engine reinstalls only these.
ARG ENGINE_SHA=
RUN ref="${ENGINE_SHA:-$ENGINE_REF}" \
 && echo "challenge-ci at $ref" \
 && Rscript -e "remotes::install_git('https://github.com/rqthomas/challenge-ci', ref = '$ref', subdir = 'tools/r', upgrade = 'never')" \
 && pip install --no-cache-dir \
      "challenge-tools[s3,parquet,weather] @ git+https://github.com/rqthomas/challenge-ci@$ref#subdirectory=tools/python" \
 && python -c "import challenge_tools.reforecast as r; assert hasattr(r, 'reference_dates')"

# A build that cannot use Python from R (reticulate) fails here, not in the daily Chronos run.
RUN Rscript -e 'library(reticulate); stopifnot(py_available(initialize = TRUE), py_module_available("torch"), py_module_available("chronos")); print(py_config())'

WORKDIR /work
