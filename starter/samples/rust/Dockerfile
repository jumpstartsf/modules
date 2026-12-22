# What runs in AWS. The dev container is .devcontainer/ at the repo root.
FROM public.ecr.aws/docker/library/rust:1-slim-trixie AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
# The dependencies alone first, so a code change doesn't rebuild them.
RUN mkdir src && echo "fn main() {}" > src/main.rs && cargo build --release --locked && rm -r src
COPY . .
RUN touch src/main.rs && cargo build --release --locked
# RDS's certificates, so the service checks it is talking to its own database.
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /rds.pem

# The program and the C library alone: no shell, no packages, not root.
FROM gcr.io/distroless/cc-debian13:nonroot
COPY --from=build /src/target/release/api /rds.pem /
ENV PGSSLMODE=verify-full PGSSLROOTCERT=/rds.pem
EXPOSE 8080
CMD ["/api"]
