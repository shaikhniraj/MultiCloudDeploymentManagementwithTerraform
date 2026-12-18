# Stage 1: build the static site with Node.
FROM node:22-alpine AS build
WORKDIR /src
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginxinc/nginx-unprivileged:1.30-alpine AS runtime

# Installing packages needs root, so switch to root for this one step only.
USER root
# Install the latest security fixes on top of the base image.
RUN apk upgrade --no-cache
# Switch back to the non-root user (101 = nginx) so the container never runs as root.
USER 101

COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /src/dist /usr/share/nginx/html
EXPOSE 8080
