FROM --platform=$BUILDPLATFORM alpine:3.22 AS fetch
RUN apk add --no-cache ca-certificates curl unzip
ARG TARGETARCH
ARG VERSION=0.40.6
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) digest=0e1f609158ed945f809f8a02ae012aa0427129c66ebb63c1aee76f2c0309373f ;; \
      arm64) digest=d22c66ceb67ca92b7d767f36d826e848a276bcfa3c197ead20bf87c42208984f ;; \
      *) echo "Unsupported architecture $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 3 "https://github.com/pocketbase/pocketbase/releases/download/v${VERSION}/pocketbase_${VERSION}_linux_${TARGETARCH}.zip" -o /tmp/pb.zip; \
    echo "$digest  /tmp/pb.zip" | sha256sum -c -; \
    unzip /tmp/pb.zip pocketbase -d /opt; \
    mkdir -p /opt/pb_data

FROM alpine:3.22
COPY --from=fetch /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=fetch /opt/pocketbase /opt/pocketbase
COPY --from=fetch --chown=65532:65532 /opt/pb_data /opt/pb_data
COPY server/pb_migrations /opt/pb_migrations
COPY apps/web/build/index.html apps/web/build/cloud.js apps/web/build/main.js apps/web/build/drive.css apps/web/build/drive.png apps/web/build/storage.svg /opt/pb_public/
USER 65532:65532
ENTRYPOINT ["/opt/pocketbase","serve","--http=0.0.0.0:8090"]
