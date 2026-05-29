# Stage 1: download and extract the NDK only.
# This layer is cached until NDK_VERSION changes.
FROM mirror.gcr.io/library/debian:bookworm-slim AS ndk-fetch
ARG NDK_VERSION=r10e
RUN apt-get update && apt-get install -y --no-install-recommends \
		ca-certificates unzip wget \
	&& rm -rf /var/lib/apt/lists/*
WORKDIR /opt
RUN wget -q https://dl.google.com/android/repository/android-ndk-${NDK_VERSION}-linux-x86_64.zip \
	&& unzip -q android-ndk-${NDK_VERSION}-linux-x86_64.zip \
	&& rm -f android-ndk-${NDK_VERSION}-linux-x86_64.zip

# Stage 2: build environment.
FROM mirror.gcr.io/library/debian:bookworm-slim
ARG NDK_VERSION=r10e

RUN apt-get update && apt-get install -y --no-install-recommends \
		ca-certificates \
		curl \
		file \
		gcc \
		make \
	python3 \
		tar \
		unzip \
		wget \
		xz-utils \
		zlib1g \
	&& rm -rf /var/lib/apt/lists/*

COPY --from=ndk-fetch /opt/android-ndk-${NDK_VERSION} /opt/android-ndk-${NDK_VERSION}

ENV ANDROID_NDK_HOME=/opt/android-ndk-${NDK_VERSION}
ENV PATH=${ANDROID_NDK_HOME}:$PATH

WORKDIR /work
VOLUME ["/out"]

CMD ["/bin/bash", "/work/build-hdparm-android.sh"]
