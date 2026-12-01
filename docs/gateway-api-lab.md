# Envoy Gateway로 댓글 API 공개하기

2026-12-01 실습에서 공개 ALB의 HTTP 80을 통해 댓글을 작성하고 앱 Pod 교체 후에도 같은 댓글을 조회했다. 학습자는 같은 `GET /comments`에 테스트 헤더를 추가해 WAF 응답이 200에서 403으로 바뀌는 것도 확인했다. 아래 그림의 HTTPS는 인증서를 연결하는 후속 구성이다. [Pod 교체 후 조회](../histories/2026-12-01-gateway-api.md#댓글-pod-교체-후-재조회) · [WAF 검증](../histories/2026-12-01-gateway-api.md#공개-alb에서-waf-허용과-차단-확인)

```mermaid
flowchart LR
    U["외부 사용자"] -->|HTTPS| A["public-a/b · 공유 ALB + WAF"]
    A -->|HTTP · 공통 대상 그룹| N["private-a/b · 워커의 고정 NodePort"]
    N -->|프록시 Service| P["Envoy 프록시 Pod"]
    G["공유 Gateway + 댓글 HTTPRoute"] -.->|선언을 읽음| E["Envoy Gateway 컨트롤러"]
    E -.->|라우팅 설정 반영| P
    P -->|"호스트와 /comments 일치"| C["comments-api의 준비된 Pod · 8080"]
```

실선은 댓글 요청이 이동하는 길이고 점선은 라우팅 설정이 전달되는 길이다. 댓글 HTTPRoute에는 목적지를 Kubernetes Service인 `comments-api:80`으로 적는다. 기본 설정에서 Envoy는 이 Service에 연결된 준비된 엔드포인트로 요청을 전달한다. ALB의 대상 그룹에는 워커를 등록한다. [Envoy 백엔드 라우팅](https://gateway.envoyproxy.io/v1.10/tasks/traffic/backend/) · [댓글 Service](../deploy/comments/templates/service.yaml)

## 1. 공식 차트와 기존 클러스터 확인

실습 기준은 이전에 이 저장소에서 로컬 렌더링한 공식 차트 `oci://docker.io/envoyproxy/gateway-helm`의 `v1.10.0`이다. 공식 호환표에서 Envoy Gateway v1.10은 Kubernetes 1.34~1.37을 지원한다. 리포지터리 루트에서 아래 명령을 실행해 현재 서버 버전, 기존 CRD, 차트가 생성할 리소스 종류를 확인한다. CRD는 Kubernetes가 새로운 종류의 객체를 저장할 수 있게 하는 정의다. [호환표](https://gateway.envoyproxy.io/news/releases/matrix/) · [Helm 설치 가이드](https://gateway.envoyproxy.io/v1.10/install/install-helm/)

```sh
kubectl --context eks-lab-dev version
kubectl --context eks-lab-dev get crd \
  gatewayclasses.gateway.networking.k8s.io gateways.gateway.networking.k8s.io \
  httproutes.gateway.networking.k8s.io envoyproxies.gateway.envoyproxy.io --ignore-not-found

helm template eg oci://docker.io/envoyproxy/gateway-helm \
  --version v1.10.0 --namespace envoy-gateway-system --include-crds \
  | awk '/^kind: / {print $2}' | sort | uniq -c
```

`get crd`가 성공하고 목록이 비어 있으면 확인한 네 종류가 아직 설치되지 않은 것이다. `helm template` 출력에 `CustomResourceDefinition`과 컨트롤러용 `Deployment`가 보이면 차트 검토를 마친다. 기존 CRD가 조회되면 먼저 설치 주체와 버전을 확인한다. 이 실습처럼 새 설치일 때는 공식 차트에서 Gateway API와 Envoy 전용 CRD를 함께 관리한다.

그다음 직접 설치할 때는 아래 명령을 사용한다. 첫 번째 완료 기준은 컨트롤러 Deployment가 Available이고 EnvoyProxy CRD가 Established인 것이다. 실제 댓글 요청을 받을 프록시는 2단계에서 공유 Gateway를 만들 때 생성된다. [공식 설치 절차](https://gateway.envoyproxy.io/v1.10/install/install-helm/)

```sh
helm install eg oci://docker.io/envoyproxy/gateway-helm \
  --version v1.10.0 --kube-context eks-lab-dev \
  --namespace envoy-gateway-system --create-namespace --wait
kubectl --context eks-lab-dev -n envoy-gateway-system rollout status deployment/envoy-gateway
kubectl --context eks-lab-dev wait --for=condition=Established \
  crd/envoyproxies.gateway.envoyproxy.io
```

## 2. 공유 Gateway와 고정 NodePort 만들기

공유 입구는 `deploy/gateway/`에, 앱별 경로는 기존 댓글 Helm 차트에 둔다. 아래 파일은 학습자가 작성할 예정이다. 표의 이름으로 시작하면 각 참조가 어떤 객체를 가리키는지 따라갈 수 있다.

| 작성할 파일 | 정의할 내용 |
| --- | --- |
| `deploy/gateway/gatewayclass.yaml` | 클러스터 범위의 GatewayClass 이름은 `envoy`, `spec.controllerName`은 `gateway.envoyproxy.io/gatewayclass-controller`로 지정한다. |
| `deploy/gateway/envoyproxy.yaml` | `envoy-gateway-system`에 EnvoyProxy `edge-proxy`를 정의한다. `spec.provider.type`은 `Kubernetes`, `spec.provider.kubernetes.envoyService.type`은 `NodePort`로 둔다. 같은 `envoyService.patch`에 `StrategicMerge`를 사용해 생성될 Service의 `spec.ports`에서 `port: 80` 항목에 고정 `nodePort`를 지정한다. |
| `deploy/gateway/gateway.yaml` | 같은 네임스페이스에 Gateway `edge`를 정의한다. `gatewayClassName`은 `envoy`, `infrastructure.parametersRef`는 그룹 `gateway.envoyproxy.io`의 `EnvoyProxy/edge-proxy`다. `http` 리스너는 HTTP 80을 사용한다. 호스트 선택은 앱 Route에 맡긴다. |
| `deploy/comments/templates/httproute.yaml` | `comments` 네임스페이스에 댓글 HTTPRoute를 작성한다. `parentRefs`는 `envoy-gateway-system/edge`의 `http` 리스너, `backendRefs`는 같은 앱 네임스페이스의 `comments-api` Service 포트 80이다. |
| `deploy/comments/values.yaml`, `deploy/environments/dev.yaml` | 차트 기본값에 Route 활성화 여부·호스트·부모 Gateway 설정을 두고 dev에서 활성화한다. 테스트 호스트로 `api.example.test`, 경로로 `/comments`를 사용할 수 있다. |

먼저 GatewayClass와 EnvoyProxy를 작성하고 적용한 뒤, 이를 참조하는 Gateway를 적용한다. Envoy의 프록시 Service 기본값은 `LoadBalancer`이므로 첫 Gateway를 만들 때부터 EnvoyProxy를 연결한다. 고정 포트의 실습 예시는 `30080`이다. 먼저 `kubectl --context eks-lab-dev get svc -A`로 사용 여부를 확인하고 나중에 Terraform 대상 그룹에도 같은 번호를 입력한다. 공유 리스너는 `allowedRoutes.namespaces.from: Selector`와 기본 네임스페이스 라벨 `kubernetes.io/metadata.name`으로 `comments` 및 `envoy-gateway-system`의 Route 연결을 허용한다. 후자는 4단계 상태 검사에 사용한다. [EnvoyProxy 연결](https://gateway.envoyproxy.io/v1.10/tasks/operations/customize-envoyproxy/) · [프록시 Service 옵션](https://gateway.envoyproxy.io/v1.10/api/extension_types/#kubernetesservicespec) · [네임스페이스 간 Route 연결](https://gateway-api.sigs.k8s.io/guides/user-guides/multiple-ns/)

**완료 기준**은 GatewayClass의 `Accepted=True`, Gateway의 `Programmed=True`, 프록시 Pod의 Ready와 프록시 Service의 `TYPE=NodePort`다. 생성된 Service 이름은 아래 라벨로 찾는다. `PORT(S)`가 예를 들어 `80:30080/TCP`이면 ALB가 접근할 포트는 30080이다. [공식 Quickstart의 Service 조회](https://gateway.envoyproxy.io/v1.10/tasks/quickstart/)

```sh
kubectl --context eks-lab-dev get gatewayclass envoy
kubectl --context eks-lab-dev -n envoy-gateway-system describe gateway edge
kubectl --context eks-lab-dev -n envoy-gateway-system get svc,pod \
  -l gateway.envoyproxy.io/owning-gateway-name=edge
```

## 3. ALB를 만들기 전에 댓글 라우팅 검증하기

댓글 차트를 렌더링해 호스트, 경로, 부모 Gateway, 백엔드 Service 포트를 확인한 뒤 기존 댓글 릴리스에 적용한다. 이 차트는 이미지 저장소와 digest를 필수로 받으므로 기존 배포에 사용한 환경 값과 이미지 입력을 함께 전달한다. HTTPRoute의 `status.parents`에서 `edge`에 대해 `Accepted=True`, `ResolvedRefs=True`인지 확인한다.

첫 터미널에서 공유 Gateway에 속한 **프록시 Service** 이름을 조회해 포트 포워딩을 연다. 두 번째 터미널에서는 같은 URL에 Host만 바꿔 보낸다.

```sh
ENVOY_SERVICE=$(kubectl --context eks-lab-dev -n envoy-gateway-system get svc \
  -l gateway.envoyproxy.io/owning-gateway-name=edge,gateway.envoyproxy.io/owning-gateway-namespace=envoy-gateway-system -o name)
kubectl --context eks-lab-dev -n envoy-gateway-system port-forward "$ENVOY_SERVICE" 18080:80
```

```sh
curl -i -H 'Host: api.example.test' http://127.0.0.1:18080/comments
curl -i -H 'Host: other.example.test' http://127.0.0.1:18080/comments
```

댓글 Route 하나만 있을 때 첫 호출은 200과 댓글 목록, 두 번째는 일치하는 Route가 없어 Envoy 404가 예상된다. 이 차이가 보이면 AWS 공개 리소스 없이도 Envoy의 호스트 매칭을 검증한 것이다. 워커의 NodePort 경로는 별도로, 접근이 허용된 VPC 내부 위치에서 같은 Host로 워커 사설 IP와 고정 포트를 호출해 확인한다.

## 4. Terraform으로 공유 ALB와 WAF 연결하기

1. **상태 검사 경로**를 먼저 준비한다. ALB의 대상 상태 검사는 워커 사설 IP를 Host로 보내므로 댓글 도메인 전용 Route로는 404가 날 수 있다. `deploy/gateway/health-route.yaml`에 호스트 제한 없이 정확히 `/healthz`만 매칭하는 HTTPRoute와 Envoy의 `HTTPRouteFilter`를 둔다. Route의 `ExtensionRef` 필터로 해당 HTTPRouteFilter를 참조해 Envoy가 직접 200을 응답하게 한다. 3단계의 포트 포워딩에서 임의 Host로 `/healthz`의 200을 먼저 확인한다. 이 검사는 프록시 도달 여부를 확인하며, 앱은 `/comments`로 따로 검증한다. [Envoy 직접 응답 필터](https://gateway.envoyproxy.io/v1.10/tasks/traffic/direct-response/) · [ALB 상태 검사 Host](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-troubleshooting.html#a-registered-target-is-not-in-service)
2. **AWS 리소스**는 `infra/cluster/alb.tf`, `waf.tf`, `variable.tf`에 정의한다. 기존 두 공개 서브넷에 공유 ALB를 두고, 리전 WAF를 연결한다. HTTPS 리스너는 같은 리전의 ACM 인증서로 TLS를 종료하고 허용된 요청을 하나의 HTTP 대상 그룹으로 보낸다. 대상 유형은 `instance`, 포트는 Envoy의 고정 NodePort, 상태 검사 경로는 `/healthz`다. 사설 워커의 Auto Scaling 그룹을 대상 그룹에 연결하고, 워커 보안 그룹에서 ALB 보안 그룹의 해당 포트 접근을 허용한다. 공개 DNS는 ALB를 가리키게 한다. 인증서·도메인·포트는 환경별 입력으로 둔다. [기존 서브넷](../infra/cluster/subnets.tf) · [워커 그룹](../infra/cluster/nodes.tf) · [AWS 대상 그룹 연결](https://docs.aws.amazon.com/autoscaling/ec2/userguide/attach-load-balancer-asg.html)
3. **외부 호출**은 대상 그룹이 Healthy인 뒤 확인한다. HTTPS로 댓글을 POST했을 때 201과 생성된 ID가 오는지, 이어서 GET했을 때 같은 ID가 보이는지 확인한다. 실습용 WAF 차단 규칙에 일치하는 요청은 403인지 따로 확인한다.
4. 현재 한 대인 워커로 기능을 먼저 검증한다. 이후 가용성 실습에서는 두 가용 영역의 워커에 프록시와 앱 복제본을 분산한다. 워커를 0대로 줄여도 ALB와 WAF 요금은 계속되므로 실습 종료 시 Terraform plan에서 공개 리소스의 삭제 범위를 확인한다. [ALB 요금](https://aws.amazon.com/elasticloadbalancing/pricing/) · [WAF 요금](https://aws.amazon.com/waf/pricing/)
