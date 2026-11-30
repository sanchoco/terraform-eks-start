package dev.eks.comments;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;
import software.amazon.awssdk.services.dynamodb.DynamoDbClient;
import software.amazon.awssdk.services.dynamodb.model.AttributeValue;

@RestController
@RequestMapping("/comments")
class CommentsController {
    record NewComment(@NotBlank @Size(max = 80) String nickname,
                      @NotBlank @Size(max = 2000) String content) {}

    record Comment(String id, String nickname, String content) {}

    private final DynamoDbClient db;
    private final String table;

    CommentsController(DynamoDbClient db, @Value("${comments.table:comments}") String table) {
        this.db = db;
        this.table = table;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    Comment create(@Valid @RequestBody NewComment input) {
        var comment = new Comment(UUID.randomUUID().toString(), input.nickname(), input.content());
        db.putItem(request -> request.tableName(table).item(Map.of(
                "id", AttributeValue.fromS(comment.id()),
                "nickname", AttributeValue.fromS(comment.nickname()),
                "content", AttributeValue.fromS(comment.content()))));
        return comment;
    }

    @GetMapping
    List<Comment> list() {
        return db.scanPaginator(request -> request.tableName(table).consistentRead(true))
                .items().stream()
                .map(item -> new Comment(item.get("id").s(), item.get("nickname").s(), item.get("content").s()))
                .toList();
    }
}
