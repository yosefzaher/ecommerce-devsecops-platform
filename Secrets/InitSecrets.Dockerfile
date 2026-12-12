FROM amazon/aws-cli:latest

RUN yum install -y jq && yum clean all

COPY fetch-secrets.sh /usr/local/bin/fetch-secrets.sh
RUN chmod +x /usr/local/bin/fetch-secrets.sh

ENTRYPOINT ["/usr/local/bin/fetch-secrets.sh"]