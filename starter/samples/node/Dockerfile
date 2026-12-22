# What runs in AWS. The dev container is .devcontainer/ at the repo root.
FROM public.ecr.aws/docker/library/node:26-trixie-slim AS build
WORKDIR /app
RUN npm install --global --allow-scripts=pnpm pnpm@12
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile --prod
COPY . .
# RDS's certificates, so the service checks it is talking to its own database.
ADD --chmod=644 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem /rds.pem

# Node alone: no shell, no package manager, not root.
FROM gcr.io/distroless/nodejs26-debian13:nonroot
WORKDIR /app
COPY --from=build /app ./
COPY --from=build /rds.pem /rds.pem
ENV NODE_ENV=production PGSSLMODE=verify-full NODE_EXTRA_CA_CERTS=/rds.pem
EXPOSE 8080
CMD ["src/main.ts"]
