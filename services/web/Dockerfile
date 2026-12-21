# -----------------------------------------------------------------------------
# File:    services/web/Dockerfile
# Author:  Niraj Shaikh
# Created: 2026-12-07
# -----------------------------------------------------------------------------
# Stage 1: build the static site with Node.
FROM node:22-alpine AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

# Stage 2: serve it with nginx running as a non-root user (no Node in the final image).
FROM nginxinc/nginx-unprivileged:1.30-alpine AS runtime

# Installing packages needs root, so switch to root for this step only.
USER root
# 1) Remove add-on modules we don't use (fewer packages, less to attack).
# 2) Point at nginx's own package source for this Alpine version.
# 3) Install security updates, then upgrade nginx past the locked version.
RUN apk del nginx-module-geoip nginx-module-image-filter nginx-module-njs nginx-module-xslt \
    && NGINX_REPO="https://nginx.org/packages/alpine/v$(cut -d. -f1,2 /etc/alpine-release)/main" \
    && apk upgrade --no-cache --repository "$NGINX_REPO" \
    && apk add --no-cache --upgrade --repository "$NGINX_REPO" nginx
# Back to the non-root user (101 = nginx).
USER 101

COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/dist /usr/share/nginx/html
EXPOSE 8080
