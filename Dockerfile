FROM ocaml/opam:debian-13-ocaml-5.4 AS core
RUN opam install --yes dune melange.6.0.1-54
WORKDIR /home/opam/codex
COPY --chown=opam dune-project dune-workspace dune ./
COPY --chown=opam core core
COPY --chown=opam js js
RUN opam exec -- dune build @npm

FROM node:24-slim AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
COPY --from=core /home/opam/codex/_build ./_build
RUN node scripts/npm/build.mjs --bundle-only

FROM node:24-slim
WORKDIR /app
COPY --from=build /app/package.json ./
COPY --from=build /app/dist ./dist
RUN mkdir -p /data && chown node:node /data
ENV GHOSTPAW_CODEX_DB=/data/codex.db
VOLUME /data
USER node
ENTRYPOINT ["node", "dist/mcp-server.js"]
