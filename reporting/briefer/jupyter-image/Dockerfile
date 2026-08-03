# Derived Briefer Jupyter runtime image: adds databricks-sql-connector +
# bakes in edu_lakehouse.py so every Python block in every Briefer
# notebook/report/data-app gets one-liner Databricks access
# (`from edu_lakehouse import gold, dq, sql`) without report authors having
# to `pip install` or paste connection boilerplate into every block.
#
# Build with reporting/briefer/ (NOT this jupyter-image/ dir) as the context,
# so the COPY below can reach edu_lakehouse.py, which lives one level up:
#   cd reporting/briefer
#   az acr build --registry <acr_login_server_short_name> \
#     --image briefer-jupyter:v0.0.111-edu -f jupyter-image/Dockerfile .
#
# Referenced by infra/azure/envs/dev/main.tf as
# `${module.acr.login_server}/${var.briefer_jupyter_image_repository}:${var.briefer_jupyter_image_tag}`
# (default repository "briefer-jupyter", tag "v0.0.111-edu").
FROM briefercloud/briefer-jupyter:v0.0.111

# Matches reporting/briefer/pyproject.toml's pin exactly -- keep these in
# sync (this Dockerfile can't `uv sync` from the lockfile at build time
# because the upstream image's Python interpreter/venv layout isn't uv's).
# Pinned to 4.3.0 (latest that installs on the upstream image's bundled
# Python; 4.4.0 requires a newer interpreter than briefer-jupyter:v0.0.111
# ships). Still >=4.0, so the AAD-token auth default edu_lakehouse.py relies
# on is present.
RUN pip install --no-cache-dir databricks-sql-connector==4.3.0

COPY edu_lakehouse.py /usr/local/lib/edu_lakehouse.py
ENV PYTHONPATH="/usr/local/lib:${PYTHONPATH}"
