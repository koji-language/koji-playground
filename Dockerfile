# The playground in one image: the server, a release of Koji to compile the programs, and the
# sandbox around them. Build with another release with --build-arg KOJI_VERSION=x.y.z.
#
# The sandbox shuts each program out of the network and limits its time, memory and files, but the
# program runs in this container: give it nothing it should not see, and run one request at a time
# per container where the host allows (PLAYGROUND_RUNS=1, as on Cloud Run with concurrency 1).

FROM debian:bookworm-slim AS koji
ARG KOJI_VERSION=0.5.0
# Set by Docker to the architecture the image is built for: amd64 or arm64.
ARG TARGETARCH
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /koji
RUN case "$TARGETARCH" in \
        amd64) arch=x64 ;; \
        arm64) arch=arm64 ;; \
        *) echo "Koji has no release for $TARGETARCH" >&2; exit 1 ;; \
    esac \
    && name="koji-${KOJI_VERSION}-linux-${arch}" \
    && base="https://github.com/koji-language/koji/releases/download/v${KOJI_VERSION}" \
    && curl -fsSLO "$base/$name.tar.gz" \
    && curl -fsSLO "$base/SHA256SUMS" \
    && grep " $name.tar.gz\$" SHA256SUMS | sha256sum -c - \
    && tar -xzf "$name.tar.gz" \
    && mv "$name" release

FROM debian:bookworm-slim AS server
COPY --from=koji /koji/release /opt/koji
WORKDIR /build
COPY src src
RUN /opt/koji/kojic build src/server.kj -o playground

FROM debian:bookworm-slim
# The sandbox needs only what Debian always has: unshare and prlimit (util-linux), timeout and env
# (coreutils).
RUN useradd --create-home --uid 10001 playground
COPY --from=koji /koji/release /opt/koji
COPY --from=server /build/playground /app/playground
COPY sandbox /app/sandbox
COPY static /app/static
WORKDIR /app
USER playground
ENV PORT=8080 \
    KOJIC=/opt/koji/kojic \
    PLAYGROUND_SANDBOX=/app/sandbox/run.sh \
    PLAYGROUND_STATIC=/app/static \
    PLAYGROUND_WORK=/tmp/koji-playground \
    PLAYGROUND_NETWORK=sandbox
EXPOSE 8080
CMD ["/app/playground"]
