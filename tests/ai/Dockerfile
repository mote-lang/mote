# The four languages of the test, in one image without access to anything else. Build it from the repository:
#   docker build -t mote-ai -f tests/ai/Dockerfile .
FROM node:24.21.0-bookworm-slim AS node
RUN npm install -g typescript@5.9 @types/node@24

FROM rust:1-slim-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends python3 make && rm -rf /var/lib/apt/lists/*
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
COPY Makefile VERSION /mote/
COPY bin /mote/bin
COPY bootstrap /mote/bootstrap
COPY compiler /mote/compiler
COPY runtime /mote/runtime
COPY std /mote/std
# The layout of an installed package, so that the cache is not kept in this folder.
RUN cd /mote && make && mkdir lib && mv build/mote-compiler lib/ && rm -rf build bootstrap compiler Makefile
COPY tests/ai/judge.py /judge.py
USER 1000
ENV HOME=/tmp XDG_CACHE_HOME=/tmp/cache
CMD ["python3", "-I", "/judge.py"]
