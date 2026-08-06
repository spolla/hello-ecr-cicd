# Custom Jenkins controller image with the tools the pipeline needs:
#   docker CLI + AWS CLI v2 + kubectl   (the stock image has none of these)
FROM jenkins/jenkins:lts

USER root

RUN apt-get update && apt-get install -y --no-install-recommends \
        curl unzip ca-certificates gnupg lsb-release && \
    # --- docker CLI (client only; talks to the host's mounted socket) ---
    install -m 0755 -d /etc/apt/keyrings && \
    curl -fsSL https://download.docker.com/linux/debian/gpg \
        | gpg --dearmor -o /etc/apt/keyrings/docker.gpg && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/debian $(lsb_release -cs) stable" \
        > /etc/apt/sources.list.d/docker.list && \
    apt-get update && apt-get install -y docker-ce-cli && \
    # --- AWS CLI v2 ---
    curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-$(uname -m).zip" -o /tmp/awscliv2.zip && \
    unzip -q /tmp/awscliv2.zip -d /tmp && /tmp/aws/install && rm -rf /tmp/aws* && \
    # --- kubectl ---
    curl -fsSL "https://dl.k8s.io/release/v1.30.0/bin/linux/$(dpkg --print-architecture)/kubectl" \
        -o /usr/local/bin/kubectl && chmod +x /usr/local/bin/kubectl && \
    rm -rf /var/lib/apt/lists/*

USER jenkins
