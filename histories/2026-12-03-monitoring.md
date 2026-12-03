# 로컬과 EKS에서 댓글 요청 지표 확인

댓글 API에 Spring Boot Actuator와 Micrometer의 Prometheus 레지스트리를 추가하고 HTTP로 조회할 관리 엔드포인트를 `health`와 `prometheus`로 설정했다. [앱 의존성](../app/pom.xml) · [엔드포인트 설정](../app/src/main/resources/application.properties)

에이전트가 DynamoDB Local을 사용해 Maven 통합 테스트 2개와 JAR 패키징 성공을 확인했다. 실행 중인 로컬 앱에서 `/actuator/health`와 `/actuator/prometheus`는 모두 HTTP 200을 반환했다.

`GET /comments` 호출 후 `/actuator/prometheus`에서 `uri="/comments"`, `method="GET"`, `status="200"`인 시계열을 확인했다. `http_server_requests_seconds_count`는 해당 요청의 누적 횟수이고, `http_server_requests_seconds_sum`은 그 요청을 처리하는 데 걸린 시간의 합계(초)다. 다음 확인 대상은 EKS에서 Prometheus가 이 값을 주기적으로 수집하는지다.

## 댓글 조회 한 번이 지표에서 어떻게 보일까?

응답에서 `# HELP`는 지표 설명, `# TYPE`은 지표 종류를 나타낸다. 측정값은 `지표이름{라벨="값"} 숫자` 형식으로 읽는다. HTTP 메서드·경로·상태 코드 같은 라벨 조합이 달라지면 별도로 집계된다. 같은 응답에는 JVM 메모리 사용량(`jvm_memory_used_bytes`)과 자바 프로세스의 CPU 사용 비율(`process_cpu_usage`)도 있다. [Prometheus 텍스트 형식](https://prometheus.io/docs/instrumenting/exposition_formats/)

에이전트가 로컬에서 지표를 읽고 `GET /comments`를 한 번 호출한 뒤 지표를 다시 읽었다. 성공한 댓글 조회 횟수는 26에서 27로, 누적 처리 시간은 0.179077002초에서 0.185190711초로 늘었다. 두 시간 값의 차이로 이번 요청에 약 6.11밀리초가 걸렸음을 알 수 있다. `_max`는 최근 측정 구간의 최댓값이어서 한동안 요청이 없으면 0이 될 수 있다. [Micrometer 타이머](https://docs.micrometer.io/micrometer/reference/concepts/timers.html)

## EKS에 배포한 댓글 앱에서도 지표가 보일까?

학습자는 EKS 접속 문제를 해결한 뒤 Argo CD 동기화와 댓글 Service 포트 포워딩 검증을 완료했다고 보고했다. Service를 통해 `GET /comments`를 호출하고 같은 앱의 `/actuator/prometheus`에서 성공한 조회 횟수를 확인했다. 다음 실습은 클러스터 안에서 Prometheus가 이 지표를 주기적으로 수집하게 만드는 것이다.

## 모니터링 values의 키와 값은 누가 정할까?

`kube-prometheus-stack` 차트가 설정 키와 기본값을 정의하고, 실습자는 바꿀 값만 Helm의 `-f` 옵션으로 전달한다. 예를 들어 차트 94.4.0의 `prometheus.prometheusSpec.retention` 기본값은 `10d`다. 이번에는 하루 동안 발생시킨 댓글 요청을 관찰하므로 `24h`를 선택했다. 에이전트가 실습 파일로 렌더링해 `kind: Prometheus`의 `spec.retention`이 `"24h"`가 되는 것을 확인했다. [차트 기본값](https://github.com/prometheus-community/helm-charts/blob/kube-prometheus-stack-94.4.0/charts/kube-prometheus-stack/values.yaml) · [Helm의 값 병합](https://helm.sh/docs/chart_template_guide/values_files/)

댓글 앱의 지표 수집을 먼저 검증하려고 Grafana, Alertmanager, kube-state-metrics, node-exporter와 기본 규칙을 잠시 껐다. 컴포넌트마다 어떤 키로 설치 여부를 결정하는지는 차트의 의존성 목록과 템플릿에서 확인할 수 있다. 예를 들어 `Chart.yaml`에서 Grafana 의존성의 조건은 `grafana.enabled`다. [차트 의존성](https://github.com/prometheus-community/helm-charts/blob/kube-prometheus-stack-94.4.0/charts/kube-prometheus-stack/Chart.yaml#L49-L65)

## ServiceMonitor 9개가 워커의 Pod 자리를 몇 개 쓸까?

에이전트가 실습 values로 렌더링한 차트에는 CoreDNS, kubelet, Prometheus 자체 등을 위한 `ServiceMonitor`가 9개 있었다. 각각은 어떤 Service를 고르고 어느 포트와 경로의 지표를 읽을지 정의하는 Kubernetes 객체다. 이 객체 자체가 쓰는 Pod 자리는 0개다. Operator가 선택된 규칙을 수집 설정에 반영하면 Prometheus가 대상마다 지표를 읽는다. 예를 들어 댓글 Service에 준비된 Pod가 두 개라면, 댓글용 규칙 하나로 두 Pod의 지표를 각각 수집할 수 있다. [공식 ServiceMonitor 예제](https://prometheus-operator.dev/docs/developer/getting-started/#using-servicemonitors)

## Helm 명령에 나오는 `oci://` 주소에서 무엇을 받을까?

댓글 배포에서는 저장소의 `deploy/comments/`가 Helm 차트이고 ECR에는 댓글 서버를 실행할 컨테이너 이미지가 있다. 모니터링 실습에서는 Helm이 GitHub Container Registry(GHCR)에서 `kube-prometheus-stack` 차트 패키지를 받는다. `oci://`는 OCI 레지스트리에서 가져오라는 표시이고, `--version 94.4.0`은 차트 버전을 고른다. Helm은 차트와 실습 values로 Kubernetes YAML을 생성한다. 실제 배포 시에는 워커 노드의 컨테이너 런타임이 Pod의 `image:`에 지정된 이미지를 사용한다. [Helm의 OCI 레지스트리 문서](https://helm.sh/docs/topics/registries/)

## Grafana를 나중에 켜도 앞서 수집한 댓글 지표를 볼 수 있을까?

에이전트가 차트 94.4.0에서 `grafana.enabled`만 바꿔 두 번 렌더링했다. 두 경우 모두 Prometheus 리소스와 Operator Deployment가 포함됐고, `true`일 때 `monitoring-grafana` Deployment(복제본 1개)와 ClusterIP Service가 추가됐다. 댓글 수집 대상이 설정되면 Prometheus는 Grafana가 꺼져 있어도 지표를 수집한다. 이후 Grafana에서 같은 Prometheus를 조회하면 그때까지 보관 중인 과거 지표도 볼 수 있다. [차트의 Grafana 설치 조건](https://github.com/prometheus-community/helm-charts/blob/kube-prometheus-stack-94.4.0/charts/kube-prometheus-stack/Chart.yaml#L61-L65)

## 댓글 API와 쿠버네티스 상태를 Grafana 한 화면에서 볼 수 있을까?

대시보드의 각 패널이 Prometheus에 서로 다른 지표를 질의하면, 같은 시간대에 댓글 응답 시간이 늘었는지, 준비된 Pod 수가 줄었는지, 워커 CPU 사용률이 올랐는지를 나란히 볼 수 있다. 댓글 요청 지표는 앱의 `/actuator/prometheus`, Kubernetes API 서버의 요청 지표는 EKS의 `/metrics`에서 나온다. 차트 기본 설정에 API 서버용 ServiceMonitor가 포함되어 있고, 설치 후 Prometheus의 Targets에서 실제 수집 성공 여부를 확인할 수 있다. [Grafana의 Prometheus 데이터 소스](https://grafana.com/docs/grafana/latest/datasources/prometheus/) · [EKS API 서버 지표](https://docs.aws.amazon.com/eks/latest/userguide/view-raw-metrics.html)

현재 실습에서 꺼 둔 kube-state-metrics는 Pod의 준비 상태와 Deployment의 복제본 수처럼 Kubernetes 객체의 상태를 제공한다. node-exporter는 워커 운영체제의 CPU·메모리·파일시스템 지표를 제공한다. Grafana에 표시할 패널에 맞춰 필요한 수집기를 고를 수 있다. [kube-state-metrics](https://github.com/kubernetes/kube-state-metrics) · [node-exporter](https://github.com/prometheus/node_exporter)

## 서비스가 늘어나면 Grafana도 하나씩 설치해야 할까?

하나의 Grafana 안에 댓글 API와 클러스터 운영을 위한 대시보드를 각각 만들 수 있다. 여러 API에서 같은 요청 지표를 수집한다면, 공통 대시보드의 서비스 선택 변수를 Prometheus 쿼리의 라벨 필터에 연결한다. 이렇게 하면 요청량·오류율·응답 시간 패널을 한 번 정의하고 서비스만 바꿔 볼 수 있다. 서비스 전용 대시보드를 추가해도 Grafana 파드 수는 그대로다. [Grafana 대시보드 변수](https://grafana.com/docs/grafana/latest/visualizations/dashboards/variables/)

## Helm에 값을 전달하려면 항상 values 파일을 만들어야 할까?

Helm은 차트 기본값, 사용자가 `-f`로 지정한 파일, `--set`으로 넘긴 값을 합쳐 템플릿에 전달한다. 예를 들어 모니터링 파일에 `grafana.enabled: false`가 있어도 `helm template`에 `--set grafana.enabled=true`를 함께 주면 해당 렌더링에서는 Grafana가 포함된다. 댓글 앱도 두 방식을 함께 쓴다. Argo CD Application의 `helm.valueFiles`가 dev 이미지 digest를, `helm.parameters`가 ECR 저장소 주소를 전달한다. 템플릿에 고정한 필드는 입력값을 받도록 작성해야 외부에서 바꿀 수 있다. [Helm 값 우선순위](https://helm.sh/docs/chart_template_guide/values_files/) · [댓글 Application 템플릿](../deploy/argocd/applications/comments-dev.yaml.tmpl)

## 개발·스테이징 환경이 같은 Helm 차트를 어떻게 공유할까?

공통 기본값은 차트의 `values.yaml`에 두고, 환경별 이미지 digest나 호스트명은 별도 파일로 관리할 수 있다. 이 프로젝트에서는 dev Application이 `valueFiles`로 `../environments/dev.yaml`을 선택한다. 스테이징을 추가한다면 같은 차트를 사용하는 다른 Application이 `stage.yaml`과 스테이징 배포 목적지를 지정할 수 있다. dev에서 검증한 이미지 digest를 스테이징 파일에 반영하면 두 환경에서 같은 이미지를 실행하면서 호스트명은 각 환경 값을 유지할 수 있다. [Argo CD의 Helm values 파일](https://argo-cd.readthedocs.io/en/stable/user-guide/helm/#values-files) · [Codefresh의 환경별 배포 예시](https://codefresh.io/docs/docs/ci-cd-guides/environment-deployments/)

## EKS에 설치한 Prometheus의 자체 지표 수집 확인

학습자는 Prometheus 준비 상태 경로(`/-/ready`)의 HTTP 200 응답과 자체 HTTP 수집 대상의 `up = 1`을 확인했다. 에이전트가 EKS에서 Operator Deployment와 Prometheus StatefulSet이 각각 `1/1 Ready`임을 확인했다. 설치된 Prometheus는 모든 네임스페이스에서 `release: monitoring` 라벨이 있는 ServiceMonitor를 선택한다. 다음 수집 대상은 `comments` 네임스페이스에 있는 댓글 앱의 `/actuator/prometheus`다.

## 댓글 ServiceMonitor도 Git으로 배포되는 이유

댓글용 ServiceMonitor는 Argo CD의 `comments-api` Application이 추적하는 차트의 템플릿이다. 에이전트가 dev 값으로 로컬 렌더링해 네임스페이스 `comments`, 라벨 `release: monitoring`, 포트 `http`, 경로 `/actuator/prometheus`를 확인했다. EKS의 Application에는 자동 동기화가 켜져 있어 이 변경이 `main`에 올라가면 Argo CD가 적용한다. 실제 댓글 지표 수집 성공 여부는 동기화 이후 Prometheus에서 확인한다.
