FROM docker.io/library/debian:bookworm-slim
ARG LUNE_VERSION=0.11.2
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git unzip \
	&& curl -fsSL --retry 5 -o /tmp/lune.zip "https://github.com/lune-org/lune/releases/download/v${LUNE_VERSION}/lune-${LUNE_VERSION}-linux-x86_64.zip" \
	&& unzip /tmp/lune.zip -d /usr/local/bin && chmod +x /usr/local/bin/lune \
	&& rm -rf /tmp/lune.zip /var/lib/apt/lists/*
WORKDIR /work
COPY . .
ENTRYPOINT ["lune", "run"]
CMD ["tests/run.luau"]
