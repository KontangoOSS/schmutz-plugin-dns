FROM alpine:3.20
RUN apk add --no-cache bash curl jq coreutils
COPY lib/ /plugin/lib/
COPY plugin.sh /plugin/
ENTRYPOINT ["bash", "/plugin/plugin.sh"]
