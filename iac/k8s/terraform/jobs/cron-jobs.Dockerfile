FROM alpine:3.23

# Set arguments for products and versions
ARG KUBECTL_VERSION=v1.36.1
# TARGETARCH is set automatically by Docker buildx ("amd64" or "arm64")
ARG TARGETARCH

# Install dependencies and AWS CLI & PostgreSQL client
# aws-cli is around ~100MB
RUN apk upgrade --no-cache && \
    apk add --update --virtual .deps --no-cache gnupg wget unzip && \
    apk add --no-cache aws-cli bash postgresql-client && \
    cd /tmp && \
    # Install kubectl for the target architecture
    wget https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${TARGETARCH}/kubectl -O /usr/local/bin/kubectl && \
    chmod +x /usr/local/bin/kubectl && \
    # Remove temporary files & build dependencies
    rm -rf /tmp/* && \
    apk del .deps

# Verify installations
RUN aws --version && kubectl version --client

RUN adduser -D -u 1000 jobrunner
USER jobrunner

CMD ["/bin/sh"]
