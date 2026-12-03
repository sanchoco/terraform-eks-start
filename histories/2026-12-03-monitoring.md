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

## Prometheus에서 댓글 수집 대상과 조회 횟수 검증

에이전트가 EKS에서 Argo CD의 `comments-api` Application이 커밋 `05960da`에 `Synced / Healthy`이고, `comments` 네임스페이스에 댓글 ServiceMonitor가 생긴 것을 확인했다. Prometheus의 쿼리 API에서 `up{namespace="comments",service="comments-api",endpoint="http"}`는 1이었다. 같은 API에서 `uri="/comments"`인 HTTP 요청 카운터를 메서드와 상태 코드별로 합산하자 `GET`, `200` 조합의 누적 횟수는 확인 시점에 4였다. Grafana에서 이 지표를 조회하는 것이 다음 실습이다.

## 댓글을 호출하고 Grafana에서 값이 바뀌기까지

학습자가 Grafana에서 조회 수가 그대로 보인다고 알려 와서 에이전트가 앱, Prometheus, Grafana 순으로 값을 비교했다. EKS 앱과 Prometheus가 처음에는 모두 13을 반환했다. 댓글 조회 후 앱이 15를 반환한 시점에도 Prometheus의 마지막 수집값은 13이었고, 다음 수집에서 15가 됐다. 이때 확인한 수집 주기는 30초였다.

Grafana Explore에서 원래 쿼리를 유지하고 시간 범위를 최근 15분, 자동 새로고침을 30초로 설정하자 화면의 현재 값도 15였다. EKS 댓글 API에 보낸 성공한 `GET /comments`가 카운터를 올리고, Grafana의 Run query는 Prometheus에 저장된 값을 다시 읽는다.

## 댓글 응답을 누가 관찰할까?

Spring MVC가 댓글 요청을 처리하면 앱 안의 Micrometer가 메서드, 경로, 응답 상태별로 요청 횟수와 처리 시간을 기록한다. 댓글 목록은 요청자에게 돌아간다. Prometheus가 보내는 요청은 별도의 `GET /actuator/prometheus`이며, 수집할 대상과 경로는 댓글 차트의 ServiceMonitor에 명시했다. 따라서 30초마다 수집이 일어나도 사용자나 테스트가 `GET /comments`를 호출해야 해당 조회 카운터가 오른다. [댓글 ServiceMonitor](../deploy/comments/templates/servicemonitor.yaml)

## monitoring.coreos.com과 댓글 수집 대상은 어떻게 연결될까?

`monitoring.coreos.com/v1`은 이 클러스터의 Kubernetes API 그룹과 버전이다. 모니터링 차트를 설치하면 `servicemonitors.monitoring.coreos.com` CRD가 `ServiceMonitor`라는 리소스 종류를 정의한다. 이후 Argo CD가 `comments` 네임스페이스에 만든 `comments-api`는 이 종류에 속하는 수집 규칙 한 개다.

Operator는 Prometheus의 선택 조건인 `release: monitoring`에 맞는 규칙을 수집 설정에 반영한다. 댓글 규칙은 `app: comments-api` 라벨이 붙은 Service를 선택한다. Prometheus는 Kubernetes가 알려 주는 해당 Service의 엔드포인트를 발견해 각 댓글 Pod의 `/actuator/prometheus`를 읽는다. 따라서 Pod가 교체돼도 동일한 Service에 연결되면 새 IP를 수집 설정에 직접 적을 필요가 없다. [Kubernetes CRD](https://kubernetes.io/docs/tasks/extend-kubernetes/custom-resources/custom-resource-definitions/) · [ServiceMonitor 공식 예제](https://prometheus-operator.dev/docs/developer/getting-started/#using-servicemonitors)

`releaseLabel`은 댓글 Helm 차트에서 정한 입력 이름이다. dev에서 이 값을 `monitoring`으로 주면 템플릿이 ServiceMonitor의 `metadata.labels.release`에 그 값을 넣는다. `monitoring`을 고른 이유는 모니터링 스택을 그 이름의 Helm 릴리스로 설치했고, 이 릴리스의 Prometheus가 같은 라벨값을 선택하도록 설정됐기 때문이다. ServiceMonitor가 생성되는 네임스페이스는 `comments`다. [모니터링 릴리스 이름](../deploy/monitoring/install.sh) · [댓글 차트의 dev 입력](../deploy/environments/dev.yaml)

## Docker Compose에서는 누가 댓글 서버를 수집 대상으로 등록할까?

독립 실행형 Prometheus는 `prometheus.yml`의 `scrape_configs`를 읽는다. 예를 들어 현재 Compose의 댓글 서비스와 같은 네트워크에서 Prometheus를 실행한다면, 수집 대상을 `api:8080`, 경로를 `/actuator/prometheus`로 지정할 수 있다. Compose의 내부 DNS가 서비스 이름을 현재 컨테이너 IP로 연결하므로 같은 서비스를 재생성해도 주소를 다시 적을 필요가 없다. Grafana에는 Prometheus를 데이터 소스로 연결한다. 같은 Prometheus가 새 앱을 수집하면 Grafana에서도 그 앱의 지표를 조회할 수 있다. [프로젝트 Compose 설정](../app/compose.yaml) · [Docker Compose 네트워크](https://docs.docker.com/compose/how-tos/networking/)

수집할 앱이 고정되어 있으면 설정 파일에 대상 주소를 명시하는 것으로 충분하다. 각 복제본을 개별 대상으로 추적하려면 Docker 서비스 디스커버리(`docker_sd_configs`)로 Docker Engine에서 컨테이너 목록을 가져오고 대상 라벨을 기준으로 걸러낼 수 있다. EKS 실습에서 쓴 ServiceMonitor는 Kubernetes와 Prometheus Operator가 제공하는 선언 방식이다. [Prometheus 수집 및 디스커버리 설정](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#docker_sd_config)

## 댓글 대시보드 두 패널 검증

학습자가 구성한 Grafana 대시보드에서 에이전트가 성공한 댓글 조회 수와 최근 5분 평균 응답 시간 패널을 확인했다. EKS Prometheus에서 두 패널과 같은 조건(`GET /comments`, HTTP 200)으로 조회한 결과, 확인 시점의 누적 조회는 28건이고 최근 5분 평균 응답 시간은 약 20.25ms였다. 이로써 댓글 테스트 호출의 횟수와 응답 시간을 Grafana에서 확인하는 5단계 완료 기준을 충족했다.

Grafana Deployment의 데이터 디렉터리는 `emptyDir`를 사용한다. 현재 대시보드를 Pod 교체 후에도 복원할 수 있도록 JSON으로 내보내 Git에 보관하는 것이 후속 작업이다. 클러스터에는 `grafana_dashboard: "1"` 라벨을 감시하는 대시보드 사이드카가 실행 중이다.

## 성공한 댓글 조회 수가 그래프 맨 오른쪽에만 보인 이유는?

에이전트가 Grafana에서 조회 수 패널의 쿼리 유형이 `Instant`임을 확인했다. 이 유형은 선택한 구간의 끝에서 식을 한 번 평가한다. 같은 `GET /comments` HTTP 200 누적 횟수를 Prometheus에서 14시 42분부터 15시 12분까지 1분 간격으로 조회하자 31개 값이 나왔고, 첫 값은 33건, 마지막 값은 57건이었다. 누적 횟수 하나를 크게 볼 때는 `Stat`과 `Instant`를, 시간에 따른 변화를 선으로 볼 때는 `Time series`와 `Range`를 조합한다. [Grafana의 Prometheus 쿼리 유형](https://grafana.com/docs/grafana/latest/datasources/prometheus/query-editor/#type)

## 요청이 없는 구간의 평균 응답 시간을 0으로 그릴 수 있을까?

최근 5분 동안 성공한 조회가 한 건도 없으면 누적 처리 시간과 횟수의 증가율이 모두 0이므로 평균식은 `0 / 0`, 즉 `NaN`을 반환한다. 그래프에서 이 구간을 0선으로 표시하려면 평균식에 `>= 0` 필터를 적용하고, `or`로 성공 요청 증가율이 0인 시점의 값을 합칠 수 있다. 요청 횟수 지표 자체가 빠져 증가율을 계산할 수 없는 시점은 빈 값으로 남는다. Grafana의 `Connect null values`는 빈 구간 양옆의 점을 잇는 표시 옵션이다. [PromQL 비교 연산자](https://prometheus.io/docs/prometheus/latest/querying/operators/#comparison-binary-operators) · [Grafana의 빈 값 연결](https://grafana.com/docs/grafana/latest/visualizations/panels-visualizations/visualizations/time-series/#connect-null-values)

에이전트가 같은 30분 구간을 1분 간격으로 조회해 두 식을 비교했다. 기존 평균식에서 `NaN`이던 23개 시점이 변경식에서 0으로 표시됐다. 이 0은 해당 구간에 평균을 낼 성공 요청이 없었다는 표시다.

## 대시보드를 로컬에서 렌더링하면 무엇이 만들어질까?

`kubectl kustomize deploy/monitoring/dashboards`는 로컬의 `kustomization.yaml`을 읽고 댓글 대시보드 JSON을 담은 ConfigMap YAML을 터미널에 출력한다. 에이전트가 렌더링 결과에서 ConfigMap 한 개와 원본과 동일한 대시보드 데이터를 확인했다. 같은 디렉터리에 `kubectl apply -k`를 실행하면 렌더링한 내용을 선택한 클러스터의 API 서버에 보내 ConfigMap을 생성하거나 갱신한다.

## 같은 Pod에서 어느 컨테이너를 골라 파일을 확인할까?

학습자가 `kubectl exec -c grafana`로 파일을 확인했을 때 컨테이너가 `ls` 실행 파일을 찾지 못했다. 컨테이너마다 사용할 수 있는 명령은 다르지만, Grafana와 대시보드 사이드카는 같은 볼륨을 `/tmp/dashboards`에 마운트한다. 에이전트가 `-c grafana-sc-dashboard`에서 같은 경로를 조회해 `comments-api.json`이 ConfigMap 데이터와 같은 19,021바이트인 것을 확인했다. 같은 시각의 로그에는 사이드카의 파일 쓰기와 Grafana의 대시보드 프로비저닝 완료가 차례로 기록됐다.
