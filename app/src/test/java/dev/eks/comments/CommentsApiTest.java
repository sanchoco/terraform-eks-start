package dev.eks.comments;

import java.util.UUID;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.web.client.HttpClientErrorException;
import org.springframework.web.client.RestClient;
import software.amazon.awssdk.services.dynamodb.DynamoDbClient;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@ActiveProfiles("local")
class CommentsApiTest {
    private static final String TABLE = "comments-test-" + UUID.randomUUID();

    @DynamicPropertySource
    static void testTable(DynamicPropertyRegistry properties) {
        properties.add("comments.table", () -> TABLE);
    }

    @AfterAll
    static void cleanUp(@Autowired DynamoDbClient db) {
        db.deleteTable(request -> request.tableName(TABLE));
    }

    @Test
    void writesAndReadsCommentOverHttp(@LocalServerPort int port) {
        var api = RestClient.create("http://127.0.0.1:" + port);
        assertThat(api.get().uri("/comments").retrieve().body(CommentsController.Comment[].class)).isEmpty();

        var result = api.post().uri("/comments").contentType(MediaType.APPLICATION_JSON)
                .body(new CommentsController.NewComment("실습", "첫 댓글"))
                .retrieve().toEntity(CommentsController.Comment.class);
        assertThat(result.getStatusCode()).isEqualTo(HttpStatus.CREATED);
        var saved = result.getBody();
        assertThat(saved.id()).isNotBlank();
        assertThat(saved.nickname()).isEqualTo("실습");
        assertThat(saved.content()).isEqualTo("첫 댓글");
        assertThat(api.get().uri("/comments").retrieve().body(CommentsController.Comment[].class))
                .containsExactly(saved);
    }

    @Test
    void rejectsBlankInput(@LocalServerPort int port) {
        var api = RestClient.create("http://127.0.0.1:" + port);
        assertThatThrownBy(() -> api.post().uri("/comments").contentType(MediaType.APPLICATION_JSON)
                .body(new CommentsController.NewComment(" ", "내용"))
                .retrieve().toBodilessEntity())
                .isInstanceOf(HttpClientErrorException.BadRequest.class);
    }
}
