FROM alpine:3.21

# Set arguments for products and versions
ARG KUBECTL_VERSION=v1.28.0

# Install dependencies and AWS CLI & PostgreSQL client
# aws-cli is around ~100MB
RUN apk add --update --virtual .deps --no-cache gnupg wget unzip && \
    apk add --no-cache aws-cli bash postgresql-client && \
    cd /tmp && \
    # Install kubectl
    wget https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/arm64/kubectl -O /usr/local/bin/kubectl && \
    chmod +x /usr/local/bin/kubectl && \
    # Remove temporary files & build dependencies
    rm -rf /tmp/* && \
    apk del .deps

# Verify installations
RUN aws --version && kubectl version --client

CMD ["/bin/sh"]
