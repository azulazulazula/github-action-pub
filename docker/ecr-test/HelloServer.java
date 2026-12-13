import com.sun.net.httpserver.HttpServer;

import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.util.Objects;

public class HelloServer {
    public static void main(String[] args) throws Exception {
        byte[] message;
        try (InputStream resource = Objects.requireNonNull(
                HelloServer.class.getResourceAsStream("/message.txt"), "message.txt is missing")) {
            message = resource.readAllBytes();
        }

        HttpServer server = HttpServer.create(new InetSocketAddress("0.0.0.0", 8080), 0);
        server.createContext("/", exchange -> {
            exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
            exchange.sendResponseHeaders(200, message.length);
            try (OutputStream response = exchange.getResponseBody()) {
                response.write(message);
            }
        });
        server.start();
    }
}
