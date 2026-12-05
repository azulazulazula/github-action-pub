FROM public.ecr.aws/docker/library/nginx:stable-alpine
ARG APP_VERSION
RUN test -n "$APP_VERSION" \
    && printf 'Fixcontena %s\n' "$APP_VERSION" > /usr/share/nginx/html/index.html \
    && printf 'ok\n' > /usr/share/nginx/html/healthz
EXPOSE 80
