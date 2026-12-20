FROM public.ecr.aws/docker/library/nginx:stable-alpine
ARG MESSAGE=Start
RUN apk add --no-cache curl netcat-openbsd \
    && if [ "$MESSAGE" = NoHttp ]; then apk add --no-cache socat; fi
ENV MESSAGE=${MESSAGE}
COPY start-container.sh /usr/local/bin/start-container.sh
EXPOSE 80
CMD ["/bin/sh", "/usr/local/bin/start-container.sh"]
