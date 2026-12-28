# PLACEHOLDER image for the four stream processors. Replace with the real images
# built in the processors' own repos. Same base and hardening as User-service.
FROM node:26-alpine
RUN apk upgrade --no-cache
ENV NODE_ENV=production
WORKDIR /app
COPY --chown=node:node app.js .
USER node
EXPOSE 8080
CMD ["node", "app.js"]
