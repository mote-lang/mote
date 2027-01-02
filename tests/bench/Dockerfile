# Mote, Rust, Go and C in one image, to measure them. `make bench` builds and starts it.
FROM golang:1-bookworm AS go

FROM rust:1-slim-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends python3 make musl-tools && rm -rf /var/lib/apt/lists/*
RUN rustup target add x86_64-unknown-linux-musl
COPY --from=go /usr/local/go /usr/local/go
ENV PATH=/usr/local/go/bin:$PATH GOCACHE=/gocache GOTOOLCHAIN=local GO111MODULE=off CGO_ENABLED=0
COPY Makefile VERSION /mote/
COPY bin /mote/bin
COPY bootstrap /mote/bootstrap
COPY compiler /mote/compiler
COPY runtime /mote/runtime
COPY std /mote/std
RUN cd /mote && make && mkdir lib && mv build/mote-compiler build/mote-start lib/ && rm -rf build bootstrap compiler Makefile
COPY tests/bench /bench
RUN musl-gcc -O2 -static -o /measure /bench/measure.c
CMD ["python3", "/bench/bench.py", "--inside"]
