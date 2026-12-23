# Builds the static Linux executable: docker build -f scripts/release/linux.Dockerfile -o out .
FROM ocaml/opam:alpine-ocaml-5.4 AS build
RUN opam install --yes dune
WORKDIR /home/opam/codex
COPY --chown=opam dune-project dune-workspace dune ./
COPY --chown=opam vendor vendor
COPY --chown=opam core core
COPY --chown=opam native native
COPY --chown=opam bin bin
ARG TARGETARCH
RUN --mount=type=cache,id=codex-$TARGETARCH,target=/home/opam/codex/_build,uid=1000,sharing=locked CODEX_STATIC=1 opam exec -- dune build --profile release ./bin/main.exe && strip -o /tmp/ghostpaw-codex _build/default/bin/main.exe

FROM scratch
COPY --from=build /tmp/ghostpaw-codex /ghostpaw-codex
