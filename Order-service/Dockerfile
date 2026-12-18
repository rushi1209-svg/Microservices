# Node 22 (active LTS; Node 18 is end-of-life and carried most of the scanner findings).
FROM node:22-alpine

# Pull in Alpine security fixes released after the base image was built (busybox
# CVE-2026-124747 was fixed in 1.38.0-r12 before node:22-alpine picked it up).
RUN apk upgrade --no-cache

# Production mode: no devDependencies, no dev-only code paths.
ENV NODE_ENV=production

WORKDIR /app

# Install first so the dependency layer is cached when only app code changes.
# npm ci installs exactly what package-lock.json says (npm install may drift).
COPY package*.json ./
# The service runs "node app.js"; npm/npx are build tools, not needed at runtime, and
# the copy bundled in the base image carries most of the scanner findings.
RUN npm ci --omit=dev && npm cache clean --force \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

# Owned by the unprivileged "node" user that ships with the image.
COPY --chown=node:node . .

# Run as non-root (Kubernetes runAsNonRoot needs a numeric/named non-root user).
USER node

EXPOSE 3001

CMD ["node", "app.js"]
