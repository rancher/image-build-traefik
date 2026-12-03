ARG GO_IMAGE=rancher/hardened-build-base:v1.27.4b2
FROM ${GO_IMAGE} AS builder
# setup required packages
RUN set -x && \
    apk --no-cache add \
    file \
    git \
    make \
    ca-certificates \
    tzdata \
    tar

# set up nonroot user
RUN addgroup -g 65532 nonroot && \
    adduser -D -H -s /sbin/nologin -h /home/nonroot -G nonroot -u 65532 nonroot

# setup the build
ARG PKG=github.com/traefik/traefik/v3
ARG TAG
ARG TRAEFIK_SRC_SHA256

# Download and extract Release src tarball, we do this instead of cloning because the
# static webui files are already generated and included in the tarball.
# Avoids needing to run a docker-in-docker build to generate the webui files.
RUN mkdir -p $GOPATH/src/${PKG}
ADD --checksum=sha256:${TRAEFIK_SRC_SHA256} https://github.com/traefik/traefik/releases/download/${TAG}/traefik-${TAG}.src.tar.gz /tmp/traefik.src.tar.gz
RUN tar -xzf /tmp/traefik.src.tar.gz -C $GOPATH/src/${PKG} && \
    rm /tmp/traefik.src.tar.gz
WORKDIR $GOPATH/src/${PKG}
COPY go-mod-overrides ./go-mod-overrides
RUN --mount=type=cache,id=gomod,target=/go/pkg/mod go-mod-replacer -local ./go-mod-overrides

RUN --mount=type=cache,id=gomod,target=/go/pkg/mod go generate
# Extract the codename from the traefik Makefile
RUN --mount=type=cache,id=gomod,target=/go/pkg/mod \
    CODENAME=$(grep "^CODENAME.*?=" Makefile | cut -d'=' -f2 | tr -d ' ') && \
    CGO_ENABLED=0 GOFIPS140=v1.26.0 go build -trimpath -ldflags "-w \
    -X github.com/traefik/traefik/v3/pkg/version.Version=${TAG} \
    -X github.com/traefik/traefik/v3/pkg/version.Codename=$CODENAME \
    -X github.com/traefik/traefik/v3/pkg/version.BuildDate=$(date -u '+%Y-%m-%d_%I:%M:%S%p')" \
    -o bin/traefik ./cmd/traefik
RUN go-assert-static.sh bin/*
RUN go version -m bin/traefik | grep -Eq '^[[:space:]]+build[[:space:]]+GOFIPS140=v1\.26\.0(-[^[:space:]]+)?$'
RUN install -s bin/* /usr/local/bin
RUN traefik version

FROM scratch
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=builder /etc/passwd /etc/group /etc/
COPY --from=builder /usr/share/zoneinfo /usr/share/
COPY --from=builder /usr/local/bin/traefik /

EXPOSE 80
VOLUME ["/tmp"]
ENTRYPOINT ["/traefik"]
