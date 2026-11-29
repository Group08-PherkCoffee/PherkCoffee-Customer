FROM debian:bookworm-slim AS build

ENV CI=true FLUTTER_SUPPRESS_ANALYTICS=true
ENV PATH="/opt/flutter/bin:${PATH}"
# Render's builder cannot restore the archive owners from Flutter's cache.
ENV TAR_OPTIONS=--no-same-owner
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git unzip xz-utils zip \
    && rm -rf /var/lib/apt/lists/* \
    && git clone --depth 1 --branch 3.47.9 https://github.com/flutter/flutter.git /opt/flutter \
    && test "$(git -C /opt/flutter rev-parse HEAD)" = c197ca5199e9ee5661e865596c9c07294dfab51c \
    && flutter precache --universal

WORKDIR /src
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get --enforce-lockfile
COPY bin/server.dart bin/local_config.dart ./bin/
COPY lib/backend ./lib/backend
RUN mkdir -p /out && dart compile exe bin/server.dart -o /out/pherk-api

FROM debian:bookworm-slim
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
WORKDIR /app
COPY --from=build /out/pherk-api ./pherk-api
COPY migrations ./migrations
ENV PHERK_API_HOST=0.0.0.0
USER 65532:65532
ENTRYPOINT ["/app/pherk-api"]
