# What runs in AWS. The dev container is .devcontainer/ at the repo root.
FROM public.ecr.aws/docker/library/golang:1.27-trixie AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o /api .
# RDS's certificates, so the service checks it is talking to its own database.
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /rds.pem

# The program alone: no shell, no packages, not root.
FROM gcr.io/distroless/static-debian13:nonroot
COPY --from=build /api /rds.pem /
ENV PGSSLMODE=verify-full PGSSLROOTCERT=/rds.pem
EXPOSE 8080
CMD ["/api"]
