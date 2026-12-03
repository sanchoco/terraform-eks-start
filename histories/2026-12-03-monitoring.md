# 로컬에서 댓글 요청 지표 확인

댓글 API에 Spring Boot Actuator와 Micrometer의 Prometheus 레지스트리를 추가하고 HTTP로 조회할 관리 엔드포인트를 `health`와 `prometheus`로 설정했다. [앱 의존성](../app/pom.xml) · [엔드포인트 설정](../app/src/main/resources/application.properties)

에이전트가 DynamoDB Local을 사용해 Maven 통합 테스트 2개와 JAR 패키징 성공을 확인했다. 실행 중인 로컬 앱에서 `/actuator/health`와 `/actuator/prometheus`는 모두 HTTP 200을 반환했다.

`GET /comments` 호출 후 `/actuator/prometheus`에서 `uri="/comments"`, `method="GET"`, `status="200"`인 시계열을 확인했다. `http_server_requests_seconds_count`는 해당 요청의 누적 횟수이고, `http_server_requests_seconds_sum`은 그 요청을 처리하는 데 걸린 시간의 합계(초)다. 다음 확인 대상은 EKS에서 Prometheus가 이 값을 주기적으로 수집하는지다.
