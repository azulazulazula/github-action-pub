FROM eclipse-temurin:21-jdk AS build
WORKDIR /src
COPY HelloServer.java message.txt ./
RUN mkdir classes \
    && javac --add-modules jdk.httpserver -encoding UTF-8 -d classes HelloServer.java \
    && jar --create --file /src/hello.jar --main-class HelloServer -C classes . message.txt

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /src/hello.jar /app/hello.jar
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["java", "--add-modules", "jdk.httpserver", "-jar", "/app/hello.jar"]
