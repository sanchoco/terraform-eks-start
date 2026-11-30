package dev.eks.comments;

import java.net.URI;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.ApplicationRunner;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Profile;
import software.amazon.awssdk.auth.credentials.AwsBasicCredentials;
import software.amazon.awssdk.auth.credentials.StaticCredentialsProvider;
import software.amazon.awssdk.regions.Region;
import software.amazon.awssdk.services.dynamodb.DynamoDbClient;
import software.amazon.awssdk.services.dynamodb.model.BillingMode;
import software.amazon.awssdk.services.dynamodb.model.KeyType;
import software.amazon.awssdk.services.dynamodb.model.ResourceInUseException;
import software.amazon.awssdk.services.dynamodb.model.ScalarAttributeType;

@Configuration
class DynamoConfiguration {
    @Bean
    @Profile("!local")
    DynamoDbClient cloudClient() {
        return DynamoDbClient.create();
    }

    @Bean
    @Profile("local")
    DynamoDbClient localClient(@Value("${dynamodb.endpoint:http://127.0.0.1:8000}") URI endpoint) {
        return DynamoDbClient.builder()
                .endpointOverride(endpoint)
                .region(Region.US_EAST_1)
                .credentialsProvider(StaticCredentialsProvider.create(AwsBasicCredentials.create("local", "local")))
                .build();
    }

    @Bean
    @Profile("local")
    ApplicationRunner prepareLocalTable(DynamoDbClient db, @Value("${comments.table:comments}") String table) {
        return args -> {
            try {
                db.createTable(request -> request.tableName(table)
                        .attributeDefinitions(key -> key.attributeName("id").attributeType(ScalarAttributeType.S))
                        .keySchema(key -> key.attributeName("id").keyType(KeyType.HASH))
                        .billingMode(BillingMode.PAY_PER_REQUEST));
            } catch (ResourceInUseException alreadyExists) {
                // A previous run or another local app instance created the table.
            }
            try (var waiter = db.waiter()) {
                waiter.waitUntilTableExists(request -> request.tableName(table));
            }
        };
    }
}
