# What runs in AWS. The dev container is .devcontainer/ at the repo root.
FROM ghcr.io/astral-sh/uv:0.14.0 AS uv

FROM public.ecr.aws/docker/library/python:3.14-slim-trixie AS build
COPY --from=uv /uv /usr/local/bin/uv
WORKDIR /app
ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy UV_PYTHON_DOWNLOADS=never
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev
COPY . .

FROM public.ecr.aws/docker/library/python:3.14-slim-trixie
# The service installs nothing, so the image needs no installer.
RUN pip uninstall --yes --root-user-action=ignore pip
WORKDIR /app
COPY --from=build /app ./
# RDS's certificates, so the service checks it is talking to its own database.
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /rds.pem
ENV PATH=/app/.venv/bin:$PATH PYTHONUNBUFFERED=1 PGSSLMODE=verify-full PGSSLROOTCERT=/rds.pem
USER 65532
EXPOSE 8080
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8080"]
