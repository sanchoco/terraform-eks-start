# 댓글 API의 요청 지표와 워커 용량

## 서비스 코드에 모니터링 의존성을 넣는 이유는 뭘까?

댓글을 몇 번 요청했고 처리에 얼마나 걸렸는지 알려면 애플리케이션의 HTTP 요청을 계측해야 한다. Spring Boot에서는 Actuator와 Micrometer의 Prometheus 레지스트리를 추가하면 Spring MVC의 요청 타이머를 Prometheus 형식으로 노출할 수 있다. 댓글 컨트롤러에 직접 타이머를 작성할 필요가 없다. NestJS에서는 커뮤니티 모듈 `@willsoto/nestjs-prometheus`로 `/metrics`를 열 수 있다. 기본 수집 대상에는 Node.js 런타임 지표가 있고, 경로별 요청 수와 처리 시간은 HTTP 미들웨어나 인터셉터에서 `prom-client`의 히스토그램으로 기록할 수 있다. [Spring Boot 메트릭](https://docs.spring.io/spring-boot/reference/actuator/metrics.html) · [NestJS Prometheus 모듈](https://github.com/willsoto/nestjs-prometheus) · [Prometheus용 Node.js 클라이언트](https://github.com/prometheus/client_js)

## 워커 두 대와 댓글 Pod 두 개는 어떻게 다를까?

EKS 관리형 노드 그룹의 `desired_size`는 Pod를 배치할 워커 EC2의 목표 대수다. 댓글 Deployment의 `replicas`는 실행할 댓글 Pod 수다. 이 실습에서는 워커를 한 대 추가해 Prometheus와 Grafana를 배치할 자리를 마련할 수 있고, 댓글 앱은 기존 복제본 한 개로 계속 실행할 수 있다. 새 워커에서도 네트워크 등 노드별 시스템 Pod가 자리를 사용한다. [워커 노드 그룹](../infra/cluster/nodes.tf) · [댓글 Deployment](../deploy/comments/templates/deployment.yaml)
