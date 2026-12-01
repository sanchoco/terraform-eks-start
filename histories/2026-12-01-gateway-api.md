# Ingress 동결과 Gateway API

## Ingress가 동결됐다면 새 댓글 API에는 무엇을 쓸까?

Kubernetes는 안정 버전인 Ingress API를 계속 지원하며 삭제 계획은 없다고 명시한다. 동결은 이 API에 새 기능을 추가하지 않는다는 의미다. Kubernetes는 새 라우팅 구성에 Gateway API를 권장한다. 이 저장소에는 댓글 Ingress가 아직 없어 기존 앱 경로를 이전하는 작업 없이 Gateway API를 실습할 수 있다. [Kubernetes Ingress 문서](https://kubernetes.io/docs/concepts/services-networking/ingress/) · [Ingress 규칙을 Gateway API로 표현하는 방법](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress/)

GatewayClass는 구현할 컨트롤러를 지정하고, Gateway는 공유 진입점과 리스너를 선언한다. 댓글 앱의 HTTPRoute는 어느 Gateway에 연결할지와 어떤 호스트·경로를 `comments-api:80`으로 보낼지를 선언한다. 실제 요청을 분기하는 위치는 구현에 따라 달라진다. AWS Load Balancer Controller의 ALB 클래스는 ALB 리스너 규칙으로 반영하고, Traefik의 Gateway API 구현을 선택하면 Traefik이 클러스터 안에서 라우팅한다. [AWS L7 Gateway 구현](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/gateway/l7gateway/) · [Traefik Gateway API 구현](https://doc.traefik.io/traefik/reference/install-configuration/providers/kubernetes/kubernetes-gateway/)

당시 Helm 값은 Ingress 실습을 전제로 AWS 컨트롤러의 ALB·NLB Gateway 기능을 모두 꺼 둔 상태였다. AWS 컨트롤러가 ALB Gateway를 담당하는 설계라면 v3.7.0에 맞는 CRD를 준비하고 ALB Gateway 기능을 켠다. Traefik이 Gateway를 담당하는 설계라면 Traefik 쪽 Gateway API 지원을 구성한다.

## 초기안으로 공유 ALB와 WAF, 내부 Traefik 선택

학습자는 AWS의 공개 진입점 한 개에서 WAF를 적용하고 앱별 호스트·경로 선택은 클러스터 안에서 학습하는 구성을 선택했다. 바깥 Gateway의 대상은 Traefik 하나이며, 안쪽 Gateway에 댓글 HTTPRoute를 연결한다. 두 Gateway는 서로 다른 컨트롤러가 담당한다. 학습자가 Terraform과 배포 설정을 직접 작성·적용하고, 에이전트는 문서·변경 가이드·검증을 맡는다.

설계 변경 시점의 EKS 조회에서 Ingress와 LoadBalancer Service는 0개였고 AWS Load Balancer Controller의 준비된 복제본은 한 개였다. 실습 계정 서울 리전의 ALB와 NLB도 0개였다. EC2 조회에서는 두 가용 영역에 걸친 공개 서브넷 두 곳에 ALB 배치 태그와 충분한 여유 IP가 있었고 사설 서브넷 두 곳에는 이 태그가 없었다. EKS에는 컨트롤러 전용 CRD 세 종류가 이미 있었다. 표준 Gateway API v1.6.3 설치 파일은 서버 dry-run을 통과했고 실제 설치는 학습자의 첫 실습으로 남겼다. [전환 가이드](../docs/gateway-api-lab.md)

## Traefik은 Kubernetes에 추가하는 확장 프로그램일까?

Gateway API는 Kubernetes 프로젝트가 정한 네트워크 규칙의 표준이고, Traefik은 이 실습에서 Helm으로 설치해 Pod로 실행할 독립적인 오픈소스 프록시다. CRD를 등록하면 Kubernetes가 `HTTPRoute` 같은 규칙을 저장할 수 있다. 이후 Traefik은 자신이 담당하는 Gateway에 연결된 규칙을 읽는다. 예를 들어 ALB에서 `GET /comments`가 도착하면 Traefik이 직접 요청을 받아 규칙에 지정한 `comments-api` Service로 전달한다. [Traefik의 Kubernetes Gateway API 구현](https://doc.traefik.io/traefik/v3.7/reference/install-configuration/providers/kubernetes/kubernetes-gateway/)

## 댓글 Service만으로 어디까지 처리할 수 있을까?

클러스터 안에서 다른 Pod가 `comments-api`를 호출하면 기본 Service가 준비된 댓글 Pod로 연결하고 Spring이 `GET /comments`와 `POST /comments`를 처리한다. Service는 IP와 포트를 기준으로 동작하므로 하나의 공개 주소에서 URL 경로에 따라 여러 Service를 고르려면 HTTP 요청을 읽는 구성 요소가 필요하다. [Kubernetes Service](https://kubernetes.io/docs/concepts/services-networking/service/)

공유 ALB와 WAF를 쓰는 두 구성 모두 경로를 Kubernetes의 `HTTPRoute`에 선언할 수 있다. AWS Load Balancer Controller가 앱별 규칙을 ALB에 반영하면 별도의 프록시 Pod 없이 공개할 수 있다. 앞서 선택한 설계는 ALB의 공통 대상을 Traefik으로 두어 앱별 경로 선택까지 클러스터 안에서 실습한다. [AWS 컨트롤러의 HTTP 라우팅](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/gateway/l7gateway/)

## 요청이 클러스터에 들어온 뒤 Gateway API가 NodePort를 고를 수 있을까?

Gateway API는 라우팅 규칙을 선언하는 API다. AWS 컨트롤러를 쓰면 `HTTPRoute`에 `/comments → comments-api:80`을 선언하고, 컨트롤러가 ALB에 리스너 규칙과 대상 그룹을 구성한다. 댓글 Service가 `NodePort`이고 대상 유형이 `instance`이면, 요청을 받은 ALB가 댓글 대상 그룹을 선택해 워커의 사설 IP와 이미 할당된 NodePort로 보낸다. Kubernetes는 그 포트에 도착한 연결을 준비된 댓글 Pod로 전달한다. 하나의 공통 포트로 받은 뒤 클러스터 안에서 URL별로 앱을 고르려면 그곳에서 HTTP를 읽고 전달할 구성 요소가 필요하다. [AWS 대상 유형](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/gateway/targetgroupconfig/#targettype) · [Kubernetes NodePort](https://kubernetes.io/docs/concepts/services-networking/service/#type-nodeport)

**인스턴스 모드에서도 AWS Load Balancer Controller가 필요할까?** AWS용 GatewayClass로 ALB를 관리하는 설계에서는 필요하다. 워커가 교체되면 컨트롤러가 대상 그룹의 노드 등록을 갱신한다. 댓글 Pod만 교체되면 Kubernetes가 Service 뒤의 대상을 갱신한다. ALB 설정과 노드 등록을 별도로 관리하는 구성에서는 컨트롤러 없이도 NodePort로 요청을 보낼 수 있다. [AWS 컨트롤러의 동기화 과정](https://kubernetes-sigs.github.io/aws-load-balancer-controller/latest/guide/gateway/l7gateway/#the-reconciliation-loop)

**도메인마다 NodePort를 정해 두면 ALBC 없이도 공개할 수 있을까?** 가능하다. DNS에서 각 도메인이 같은 공개 ALB를 가리키게 하고, ALB의 HTTPS 리스너에서 호스트 이름에 따라 대상 그룹을 선택한다. 예를 들어 댓글 대상 그룹은 워커 인스턴스의 고정 NodePort로 전달한다. 같은 포트를 Kubernetes Service와 대상 그룹에 지정하고, 워커의 Auto Scaling 그룹에 대상 그룹을 연결하면 워커 교체 시 등록도 자동화할 수 있다. 이 구성에서 도메인 규칙은 Terraform 등으로 관리하는 ALB 설정에 있다. [ALB 호스트 조건](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/rule-condition-types.html#host-conditions) · [Auto Scaling 그룹과 대상 그룹 연결](https://docs.aws.amazon.com/autoscaling/ec2/userguide/attach-load-balancer-asg.html)

## ALB에 공통 대상 그룹 하나만 두고 EKS 안에서 앱을 고를 수 있을까?

Terraform이 공개 ALB와 워커 대상 그룹을 관리하고 ALB가 모든 요청을 같은 NodePort로 보내는 구조도 가능하다. 이때 NodePort는 내부 게이트웨이 프록시의 Service에 할당한다. 프록시는 Gateway API의 `HTTPRoute`를 읽고 요청의 호스트나 경로에 맞는 앱 Service로 전달한다. 앱들은 기존 ClusterIP를 써도 된다. ALBC 없이 운영할 수 있는 이유는 AWS 리소스 관리를 Terraform과 워커 Auto Scaling 그룹이 맡기 때문이다. Gateway API 규칙을 실제 요청에 적용할 프록시는 여전히 필요하다. [Kubernetes Gateway API와 HTTPRoute](https://kubernetes.io/docs/concepts/services-networking/gateway/#httproute)

## 댓글 앱의 클러스터 내부 도메인은 누가 정할까?

Service에 이름을 붙이고 배포할 네임스페이스를 정하면 클러스터 DNS가 그 조합으로 이름을 제공한다. 댓글 Service의 이름은 `comments-api`, 네임스페이스는 `comments`다. 클러스터 도메인이 기본값이면 전체 주소는 `comments-api.comments.svc.cluster.local`이고 현재 ClusterIP Service의 가상 IP로 해석된다. 같은 네임스페이스의 Pod에서는 `http://comments-api/comments`로 호출할 수 있다. 댓글 앱과 같은 네임스페이스에 둔 HTTPRoute는 외부 호스트·경로를 조건으로 삼고, 목적지를 Service 이름 `comments-api`와 Service 포트 `80`으로 지정한다. [Service 설정](../deploy/comments/templates/service.yaml) · [Kubernetes Service DNS](https://kubernetes.io/docs/concepts/services-networking/dns-pod-service/#services)

## 공통 NodePort를 공개 ALB의 대상으로 확정

학습자는 외부 도메인이 공개 ALB 하나를 가리키고, 모든 허용 요청을 게이트웨이 Service의 NodePort로 받은 뒤 EKS 안에서 앱을 고르는 구성을 선택했다. Terraform이 리전 WAF와 ALB, 사설 워커의 Auto Scaling 그룹과 대상 그룹의 연결을 맡는다. 클러스터에는 공통 Gateway 하나를 두고 댓글 HTTPRoute가 `comments-api:80`을 가리킨다. AWS Load Balancer Controller 없이 앱별 라우팅을 Kubernetes에서 운영하는 이유와 공통 포트의 역할을 직접 검증하는 것이 목표다.

EKS에서 표준 GatewayClass·Gateway·HTTPRoute CRD가 아직 등록되지 않은 것을 조회했다. 구현 후보인 Envoy Gateway v1.10.0의 공식 Helm 차트는 로컬 렌더링에서 CRD 21개와 컨트롤러 Deployment 한 개를 출력했다. 클러스터 배포와 실제 요청 검증은 학습자가 직접 진행할 다음 단계다. [전환 실습 가이드](../docs/gateway-api-lab.md)

## 기존 AWS Load Balancer Controller 정리 완료

학습자의 요청으로 에이전트가 이전 ALBC 실습을 정리했다. 시작 시점에 Helm 릴리스는 이미 없었고 컨트롤러 Deployment와 웹훅도 조회되지 않았다. Ingress·LoadBalancer Service·TargetGroupBinding과 서울 리전의 ALB·NLB는 0개였다.

저장소의 전용 Helm 값 파일, IAM 정책 JSON과 Terraform 정의를 정리했다. 저장한 plan에서 ALBC의 IAM 역할·정책·정책 연결·Pod Identity 연결 네 건만 삭제되는지 확인한 뒤 적용했다. 후속 plan은 `No changes`였다. 댓글 Deployment는 `1/1 Ready`, Service는 `ClusterIP`, Pod Identity Agent는 `ACTIVE`였다. EKS의 댓글 Service를 통해 `GET /comments`를 호출해 기존 댓글 두 건을 조회했다.

## 별도 프록시 설치 없이 Kubernetes의 Gateway API를 쓸 수 있을까?

Gateway API는 Kubernetes 프로젝트의 표준이고, 호스트와 경로를 읽어 실제 앱을 선택하는 구현체는 별도로 필요하다. 현재 Terraform 구성에서 설치할 소프트웨어를 줄이는 방법은 ALB 리스너에서 경로를 선택해 앱별 NodePort로 보내는 것이다. EKS Auto Mode에서는 AWS가 Gateway API 컨트롤러를 운영하며, `HTTPRoute`의 규칙을 ALB에 반영한다. 두 경우 모두 분기 지점은 ALB다. 공통 NodePort 뒤에서 앱을 고르는 설계와는 이 지점이 다르다. [Kubernetes Gateway API](https://kubernetes.io/docs/concepts/services-networking/gateway/) · [EKS 관리형 Gateway API](https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-gateway-api.html)

## 기본 Ingress를 쓰면 별도 컨트롤러 없이 경로가 열릴까?

`networking.k8s.io/v1`의 Ingress는 Kubernetes 기본 리소스라서 CRD 설치 없이 호스트와 경로를 선언할 수 있다. 그런 규칙을 읽어 실제 요청 경로에 반영하는 Ingress 컨트롤러는 별도로 필요하다. 예를 들어 AWS Load Balancer Controller는 댓글 Ingress를 ALB 리스너 규칙으로 반영하므로 실제 도메인·경로 분기는 ALB에서 일어난다. 공통 NodePort 뒤에서 분기하려면 그 포트로 들어온 HTTP 요청을 읽을 프록시가 필요하다. [Ingress 사용 조건](https://kubernetes.io/docs/concepts/services-networking/ingress/#prerequisites) · [EKS의 ALB Ingress](https://docs.aws.amazon.com/eks/latest/userguide/alb-ingress.html)

프록시를 함께 제공하는 Ingress 컨트롤러를 선택하면, 그 프록시의 Service 하나에만 NodePort를 할당하고 Terraform의 ALB 대상 그룹을 연결할 수 있다. 앱별 규칙은 Ingress에 적고 댓글 Service는 ClusterIP를 유지한다. 이 경로에는 ALBC와 Gateway API가 필요하지 않다.

## 내부 Ingress 프록시로 공개 경로 확정

학습자는 공유 ALB와 WAF를 Terraform으로 관리하고, 클러스터 내부의 도메인·경로 규칙은 Kubernetes 기본 리소스인 Ingress로 작성하기로 했다. ALB의 기본 전달 대상은 사설 워커의 공통 NodePort다. 이 포트를 Ingress 프록시 Service에 할당하고 댓글 Ingress에서 기존 `comments-api:80`을 백엔드로 참조한다. 프록시가 클러스터 안에서 요청을 받아 앱을 고르므로 새 앱의 경로는 해당 앱의 차트에 추가할 수 있다.

Gateway API CRD 및 Envoy Gateway를 설치하는 이전 실습안은 여기서 종료했다. Ingress 컨트롤러의 제품·버전과 NodePort 번호는 구현 단계에서 정한다. 이번에 확정한 것은 설계이며, 마지막 실행 검증 범위는 EKS 내부 Service를 통한 댓글 조회까지다. [Ingress 실습 가이드](../docs/ingress-lab.md)

## 내부에서 라우팅한다면 Ingress와 Gateway API의 차이는 무엇일까?

공통 NodePort 뒤에서 호스트와 경로를 읽는 설계라면 두 방식의 요청 경로는 같다. Ingress는 앱의 호스트·경로와 백엔드 Service를 한 리소스에 적는다. Gateway API는 공통 입구의 리스너를 Gateway에, 앱 경로를 HTTPRoute에 적어 따로 관리할 수 있다. Kubernetes가 Ingress API를 기본 제공한다는 사실은 프록시까지 기본 제공한다는 뜻이 아니다. 클러스터에 라우팅 소프트웨어를 추가로 운영하지 않는 것이 우선이라면 현재 실습에서는 Terraform이 관리하는 ALB가 앱을 선택하는 방식도 가능하다. [공식 API 비교](https://gateway-api.sigs.k8s.io/guides/getting-started/migrating-from-ingress/)

## 공개 경로를 Gateway API로 변경

학습자는 두 방식 모두 클러스터 안에서 HTTP 요청을 전달할 구현체가 필요하다는 점을 확인한 뒤, 공통 리스너를 Gateway에 두고 댓글의 호스트·경로 규칙을 HTTPRoute에 두는 방식으로 변경했다. 공개 ALB와 WAF는 Terraform이 관리하고 워커의 공통 NodePort로 요청을 전달한다. 댓글 백엔드는 기존 ClusterIP Service인 `comments-api:80`이다.

이번 변경은 설계와 학습 문서에 반영했다. 게이트웨이 컨트롤러·프록시의 제품과 차트 버전은 확정하지 않았다. [Gateway API 실습 가이드](../docs/gateway-api-lab.md)

## 내부 게이트웨이는 오픈소스여야 할까? 어떤 구현체가 많이 쓰일까?

Gateway API는 호스트·경로와 목적지 Service를 선언하는 표준이다. 이 설계에서는 컨트롤러가 규칙을 읽고, 공통 NodePort 뒤의 프록시가 실제 요청에 그 규칙을 적용한다. 구현체의 라이선스는 선택할 수 있다. 예를 들어 NGINX Gateway Fabric은 요청 처리에 NGINX Open Source와 상용 NGINX Plus를 모두 지원한다. [Kubernetes Gateway API](https://kubernetes.io/docs/concepts/services-networking/gateway/) · [NGINX의 두 프록시 선택지](https://docs.nginx.com/nginx-gateway-fabric/overview/nginx-plus/)

Kubernetes의 공식 구현체 목록은 표준 적합성을 보여 준다. 조사한 공개 자료에서 제품별 운영 클러스터 점유율 1위는 확인할 수 없었다. 실제 채택 사례로 SAP는 여러 인프라의 수백 개 클러스터에서 Envoy Gateway를 운영한다고 공개했다. 이번 실습에서 Envoy Gateway를 우선 검토할 근거는 프록시 Service의 NodePort 지원과, 댓글 HTTPRoute를 바꿨을 때 컨트롤러가 설정을 반영하고 프록시가 요청을 전달하는 과정을 따로 관찰할 수 있다는 점이다. [공식 구현체 목록](https://gateway-api.sigs.k8s.io/docs/implementations/list/) · [SAP 운영 사례](https://gateway.envoyproxy.io/news/case-studies/sap/sap/) · [Envoy 프록시 Service 설정](https://gateway.envoyproxy.io/v1.10/api/extension_types/#kubernetesservicespec)

## 내부 게이트웨이로 Envoy Gateway 선택

학습자는 공통 NodePort 뒤에서 댓글 요청을 라우팅할 구현체로 Envoy Gateway를 선택했다. Envoy Gateway 컨트롤러가 공유 Gateway와 앱별 HTTPRoute를 읽고, Envoy 프록시가 그 설정에 따라 요청을 전달한다. 공식 차트 v1.10.0을 실습 기준으로 삼고, 첫 Gateway에서 프록시 Service를 NodePort로 생성하도록 계획했다. [공식 차트 설치 가이드](https://gateway.envoyproxy.io/v1.10/install/install-helm/) · [EnvoyProxy 설정](https://gateway.envoyproxy.io/v1.10/tasks/operations/customize-envoyproxy/)

공개 리소스에 비용이 발생하기 전에 프록시로 포트 포워딩해 같은 경로에 Host만 바꾼 두 요청을 비교한다. 그 후 Terraform으로 ALB·WAF를 연결하고 공개 주소에서 댓글 작성·조회를 확인한다. 이번에 완료한 범위는 구현체 결정과 계획 갱신이며, 컨트롤러 설치와 공개 호출은 후속 실습이다. [Envoy Gateway 실습 가이드](../docs/gateway-api-lab.md)

## Envoy Gateway 설치로 무엇이 생겼을까?

설치 전 학습자가 공유한 출력에서는 GatewayClass, Gateway, HTTPRoute, EnvoyProxy 네 종류의 CRD가 조회되지 않았다. 설치 후 EKS에서 직접 조회하니 네 CRD가 모두 `Established=True`였다. CRD 등록은 Kubernetes API가 그 종류의 객체를 저장할 수 있게 하는 단계다. 예를 들어 HTTPRoute라는 종류를 등록한 다음, 댓글 앱용 HTTPRoute 객체에 실제 호스트·경로·Service를 적는다. [Kubernetes 사용자 정의 리소스](https://kubernetes.io/docs/concepts/extend-kubernetes/api-extension/custom-resources/)

`envoy-gateway-system`에서 컨트롤러 Deployment가 `1/1 Ready`, 컨트롤러 Pod가 `Running`인 것을 확인했다. 이때 네 종류의 실제 객체는 클러스터 전체에서 0개였고, 해당 네임스페이스에는 컨트롤러용 ClusterIP Service가 있었다. 다음 단계에서 공유 Gateway를 선언하면 컨트롤러가 Envoy 프록시와 그 Service를 구성한다. 이후 댓글 HTTPRoute를 연결하면 프록시가 들어온 요청의 호스트와 경로를 보고 댓글 백엔드를 선택한다. [Envoy Gateway 설치 순서](https://gateway.envoyproxy.io/v1.10/install/install-helm/)

## 공유 Gateway와 고정 NodePort 확인

EKS에서 공유 Gateway `edge`의 `Accepted=True`와 `Programmed=True`를 확인했다. 이 Gateway에 속한 프록시 Pod 한 개는 두 컨테이너가 모두 Ready였고, Service는 `80:30080/TCP`로 생성됐다. 다음 검증은 댓글 HTTPRoute를 붙인 뒤 프록시를 통해 `GET /comments`를 호출하는 것이다. [공유 Gateway 설정](../deploy/gateway/gateway.yaml) · [NodePort 설정](../deploy/gateway/envoyproxy.yaml)

## 댓글 HTTPRoute 연결 확인

EKS에서 댓글 Helm 릴리스의 리비전 5가 `deployed`였고, Envoy 컨트롤러가 `edge`의 `http` 리스너에 대해 보고한 두 조건이 모두 현재 Route 세대(1)에 해당하는 것을 확인했다. `Accepted=True`는 Route가 수락됐다는 뜻이고, `ResolvedRefs=True`는 백엔드인 `comments-api:80` 참조를 해석했다는 뜻이다. 다음에는 Envoy로 `GET /comments`를 보내 등록한 호스트와 다른 호스트의 응답을 비교한다. [댓글 HTTPRoute 템플릿](../deploy/comments/templates/httproute.yaml)

## Envoy에서 호스트별 댓글 응답 확인

학습자가 Envoy 프록시 Service에 포트 포워딩한 뒤 같은 `GET /comments`를 두 번 호출해 결과를 확인했다. `Host: api.example.test`는 댓글 HTTPRoute와 일치해 200을 반환했고, `Host: other.example.test`는 일치하는 Route가 없어 404를 반환했다. 두 요청 모두 로컬 포트 포워딩을 사용했다. 워커의 사설 IP와 NodePort로 들어오는 연결은 이후 별도로 검증한다. [dev 호스트 설정](../deploy/environments/dev.yaml) · [실습 가이드](../docs/gateway-api-lab.md)

## apiVersion과 kind를 보면 spec의 구조를 어떻게 찾을까?

Kubernetes의 `apiVersion`은 API 그룹과 버전을 나타낸다. Service가 속한 코어 그룹은 그룹 이름이 비어 있어 `v1`로 표기한다. HTTPRoute는 `gateway.networking.k8s.io/v1`, Envoy의 HTTPRouteFilter는 `gateway.envoyproxy.io/v1alpha1`을 사용한다. 도메인처럼 생긴 그룹 이름은 클러스터 API 안에서 각 그룹을 구분한다. 댓글 차트의 `Chart.yaml`에 있는 `apiVersion: v2`는 Helm이 읽는 차트 형식 버전이다. [Kubernetes API 개념](https://kubernetes.io/docs/reference/using-api/api-concepts/) · [Helm 차트 형식](https://helm.sh/docs/topics/charts/)

`apiVersion`과 `kind`를 함께 보면 해당 객체의 스키마를 찾을 수 있다. 상태 검사 예제에서 HTTPRoute의 `spec.rules`는 어떤 요청에 필터를 적용할지, HTTPRouteFilter의 `spec.directResponse`는 어떤 응답을 보낼지 정의한다. `kubectl explain httproutefilter.spec.directResponse --api-version=gateway.envoyproxy.io/v1alpha1`로 설치된 버전의 필드와 자료형을 확인할 수 있다. 이름 참조가 실제로 연결됐는지는 적용 후 HTTPRoute의 `ResolvedRefs` 조건에서 확인한다. [kubectl explain](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_explain/) · [Envoy 직접 응답 필터](https://gateway.envoyproxy.io/v1.10/tasks/traffic/direct-response/)

## 포트 포워딩으로 healthz 응답 확인

학습자가 Envoy 프록시 Service로 포트 포워딩해 `GET /healthz`에서 HTTP 200과 본문 `ok`를 확인했다. 이 호출은 Envoy의 직접 응답 규칙을 검증했다. 워커 사설 IP의 NodePort `30080`으로 들어오는 경로는 VPC 안에서 별도로 확인한다. [상태 검사 Route](../deploy/gateway/health-route.yaml)

## NodePort 점검 Pod가 시작되지 않은 이유

학습자가 같은 이름으로 점검 Pod를 다시 만들 때 `AlreadyExists`를 받았다. EKS에서 기존 Pod를 조회한 결과, 안내에 사용한 `curlimages/curl:8.23.0.2` 태그를 레지스트리에서 찾지 못해 `ImagePullBackOff` 상태였다. 컨테이너가 시작되기 전이라 NodePort로 요청을 보내는 단계까지 도달하지 못했다. Docker Hub 매니페스트에서 대체 태그 `curlimages/curl:8.17.0`과 워커용 `linux/amd64` 이미지를 확인했다. 이 태그로 재시도해 `/healthz`의 200 응답을 확인할 예정이다.

## ALB에서 워커로 가는 요청에 왜 egress와 ingress가 모두 필요할까?

보안 그룹이 붙은 리소스를 기준으로 들어오는 연결이 ingress, 나가는 연결이 egress다. 사용자가 ALB의 HTTPS 리스너에 접속하는 연결과, ALB가 워커의 NodePort에 접속하는 연결은 별개다. 워커로 가는 연결은 ALB에서 보면 egress이고 워커에서 보면 ingress다. 대상 그룹은 전달할 대상과 포트를 정하고, 보안 그룹은 그 연결을 허용할 범위를 정한다. [AWS ALB 보안 그룹](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-update-security-groups.html)

```text
사용자 ── TCP 443 ──▶ ALB                   ALB ingress
                     ALB ── TCP 30080 ──▶ 워커   ALB egress · 워커 ingress
```

한 TCP 규칙의 `from_port`와 `to_port`는 허용할 목적지 포트 범위의 양 끝이다. 포트 하나만 허용하면 두 값이 같다. AWS 보안 그룹은 허용된 연결을 추적하므로, Envoy의 응답과 ALB가 클라이언트로 보내는 응답에는 각각의 연결에 대한 역방향 규칙을 추가할 필요가 없다. [AWS 보안 그룹의 연결 추적](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html)

## ALB의 for 표현식은 어떻게 공개 서브넷 ID만 고를까?

`for_each = var.subnets`로 서브넷을 만들면 입력 맵의 키가 리소스 인스턴스의 키가 된다. 예를 들어 `var.subnets["public-a"].public`에는 작성자가 정한 공개 여부가, `aws_subnet.eks["public-a"].id`에는 AWS 서브넷 ID가 있다. 두 값을 같은 키로 찾을 수 있다. [서브넷 입력](../infra/cluster/variable.tf) · [서브넷 생성](../infra/cluster/subnets.tf)

`[for name, subnet in aws_subnet.eks : subnet.id if var.subnets[name].public]`에서 `name`은 현재 키, `subnet`은 해당 리소스다. `if` 조건이 참인 항목마다 콜론 뒤의 `subnet.id`를 결과에 담는다. 현재 입력에서는 `public-a`와 `public-b` 두 서브넷의 ID가 ALB에 전달된다. [ALB 설정](../infra/cluster/alb.tf) · [Terraform for 표현식](https://developer.hashicorp.com/terraform/language/expressions/for)

## 개인 도메인이나 인증서 없이 ALB로 댓글 API를 호출할 수 있을까?

공개 ALB를 생성하면 AWS가 DNS 이름을 할당한다. 해당 이름으로 HTTP 리스너에 접속할 때는 도메인 구입이나 인증서 발급이 필요하지 않다. 현재 댓글 HTTPRoute는 `api.example.test` 호스트를 요구하므로, curl에서는 URL에 ALB DNS를 쓰고 Host 헤더에 테스트 호스트를 넣어 Envoy 라우팅을 확인할 수 있다. 브라우저 주소창에서 ALB DNS로 댓글을 열려면 해당 이름을 Route의 호스트에 포함하는 방법도 있다. [AWS ALB 문서](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/application-load-balancers.html) · [댓글 HTTPRoute](../deploy/comments/templates/httproute.yaml)

ALB 자체가 HTTPS를 종료하려면 리스너에 인증서가 필요하다. 개인 도메인 없이 클라이언트에 HTTPS 주소를 제공하는 다른 방법으로는 CloudFront 배포의 기본 도메인과 AWS 제공 인증서를 쓸 수 있다. 이때 클라이언트에서 CloudFront까지와 CloudFront에서 ALB까지의 연결 프로토콜은 각각 설정한다. [ALB HTTPS 리스너](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/create-https-listener.html) · [CloudFront의 기본 HTTPS 주소](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-https-viewers-to-cloudfront.html)

## ALB 대상 그룹에서 워커 상태 확인

학습자가 공유한 EC2 콘솔에서 포트 `30080`에 등록된 워커가 처음에는 `Unused`로 표시됐고 이후 `Healthy`로 바뀌었다. Terraform state에서도 ALB, HTTP 리스너, 대상 그룹, 워커 Auto Scaling 그룹 연결을 확인했다. [ALB 구성](../infra/cluster/alb.tf)

상태 검사는 워커의 NodePort로 `GET /healthz`를 보내 HTTP 200을 기대한다. 이 경로에는 Envoy가 직접 응답한다. 다음 검증은 내 PC에서 ALB DNS로 `/comments`를 호출하고 댓글 HTTPRoute의 호스트 `api.example.test`를 지정해 실제 댓글 목록을 받는 것이다. [상태 검사 Route](../deploy/gateway/health-route.yaml) · [댓글 호스트 설정](../deploy/environments/dev.yaml)

## 공개 ALB를 통한 댓글 조회

학습자의 요청으로 에이전트가 AWS CLI에서 공개 ALB가 `active`이고 HTTP 80 리스너의 기본 동작이 Envoy 대상 그룹으로 전달하도록 설정된 것을 확인했다. 그룹에는 워커 한 대가 포트 `30080`에 `healthy`로 등록돼 있었다. [ALB 구성](../infra/cluster/alb.tf)

로컬 CLI에서 포트 포워딩 없이 ALB DNS에 `curl`로 두 번 요청했다. `GET /healthz`는 HTTP 200과 본문 `ok`를 반환했다. 같은 주소로 `Host: api.example.test`를 지정한 `GET /comments`는 HTTP 200과 기존 댓글 2건이 담긴 JSON 배열을 반환했다. 각 항목에 `id`, `nickname`, `content` 필드가 있었다. [상태 검사 Route](../deploy/gateway/health-route.yaml) · [댓글 HTTPRoute](../deploy/comments/templates/httproute.yaml)

## 공개 ALB를 통한 댓글 작성과 재조회

학습자가 공개 ALB로 `POST /comments`를 보내 댓글을 작성한 뒤, `GET /comments` 목록에서 작성 응답과 같은 `id`를 확인했다고 보고했다. 다음 실습에서는 이 댓글을 그대로 두고 앱 Pod를 교체한 뒤, 새 Pod에서도 같은 `id`를 읽을 수 있는지 확인한다. [댓글 저장·조회 구현](../app/src/main/java/dev/eks/comments/CommentsController.java) · [댓글 Deployment](../deploy/comments/templates/deployment.yaml)

## 댓글 Pod 교체 후 재조회

학습자는 댓글 Pod를 교체한 뒤 공개 ALB로 다시 조회해, 교체 전에 작성한 댓글의 ID와 내용이 같았다고 확인했다. 앱은 댓글을 DynamoDB 테이블에 저장하며 새 Pod도 같은 테이블을 읽는다. [댓글 저장·조회 구현](../app/src/main/java/dev/eks/comments/CommentsController.java)

## WAF 규칙 이름을 바꾸면 무엇이 교체될까?

이 프로젝트의 AWS provider 5.100.0은 Web ACL 내부의 `rule`을 집합으로 관리한다. 기존 블록의 `rule.name`만 바꾸면 plan 안에서 옛 규칙에 `-`, 새 이름의 규칙에 `+`가 표시될 수 있다. 상위 리소스에는 `~`가 표시되며, provider는 같은 Web ACL의 ID로 `UpdateWebACL`을 호출해 변경된 규칙 목록을 보낸다. 적용 후 그 목록에는 새 이름의 규칙 하나가 남고 ALB 연결도 유지된다. [AWS provider의 규칙 스키마와 업데이트 구현](https://github.com/hashicorp/terraform-provider-aws/blob/v5.100.0/internal/service/wafv2/web_acl.go) · [AWS UpdateWebACL](https://docs.aws.amazon.com/waf/latest/APIReference/API_UpdateWebACL.html)

Web ACL 자체의 `name`을 바꾸면 이 provider는 ACL 교체를 계획한다. Terraform 주소의 마지막 이름인 `aws_wafv2_web_acl.alb`의 `alb`만 바꾸고 싶다면, 참조를 새 주소로 고치고 `moved` 블록으로 이전 주소와 연결해 기존 AWS 객체를 계속 관리할 수 있다. [Terraform 리소스 주소 변경](https://developer.hashicorp.com/terraform/language/modules/develop/refactoring)

## Terraform 파일과 블록의 깊이는 어떻게 정할까?

`terraform -chdir=infra/cluster plan`을 실행하면 Terraform은 이 디렉터리 바로 아래의 `.tf` 파일들을 하나의 루트 모듈로 읽는다. 그래서 `waf.tf`에 있는 연결 리소스가 `alb.tf`에서 선언한 `aws_lb.edge.arn`을 참조할 수 있다. 하위 디렉터리를 별도 모듈로 구성해 같은 plan에 포함하려면 부모에서 `module` 블록으로 호출한다. [Terraform 파일과 모듈 구조](https://developer.hashicorp.com/terraform/language/files)

파일 안에서는 중괄호가 설정의 소속을 정한다. Web ACL 바로 아래의 `visibility_config`는 ACL 전체에, `rule` 안의 `visibility_config`는 해당 규칙에 적용된다. 같은 ACL에 규칙을 하나 더 정의할 때는 기존 `rule` 옆에 두 번째 `rule`을 둔다. [WAF 설정](../infra/cluster/waf.tf) · [Terraform 블록 문법](https://developer.hashicorp.com/terraform/language/syntax/configuration)

## Gateway 배포가 Terraform 적용의 선행 조건일까?

`terraform -chdir=infra/cluster graph`에서 워커를 대상 그룹에 등록하는 리소스는 EKS 노드 그룹과 ALB 대상 그룹을 참조했다. 리스너는 ALB와 대상 그룹을, WAF 연결은 ALB와 Web ACL을 참조했다. 이 그래프에는 Kubernetes Gateway나 HTTPRoute가 없다. 대상 그룹에는 숫자 포트 `30080`과 경로 `/healthz`를 미리 지정할 수 있어, Gateway를 설치하려고 `infra/cluster`의 apply를 두 번으로 나눌 필요가 없다. 별도 루트인 `infra/data`의 댓글 테이블은 클러스터 IAM 정책이 이름으로 조회하므로 먼저 존재해야 한다. [ALB와 워커 연결](../infra/cluster/alb.tf) · [테이블 조회와 IAM 정책](../infra/cluster/iam.tf)

클러스터를 만든 뒤 Envoy Gateway 컨트롤러와 CRD를 설치하고, 공유 Gateway와 상태 검사 Route를 배포한다. Envoy가 고정 NodePort로 들어온 `/healthz`에 200을 반환하면 ALB의 주기적인 상태 검사가 이를 감지한다. 댓글 요청이 성공하려면 댓글 앱과 Service, 해당 호스트를 매칭하는 HTTPRoute도 준비돼야 한다. 실습 중 Envoy를 먼저 검증한 것은 각 구간의 동작을 따로 확인하기 위한 순서였다. [Envoy NodePort](../deploy/gateway/envoyproxy.yaml) · [상태 검사 Route](../deploy/gateway/health-route.yaml) · [ALB 대상 상태 검사](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/target-group-health-checks.html)

## 공개 ALB에서 WAF 허용과 차단 확인

학습자가 공개 ALB에 HTTP로 `GET /comments`를 두 번 보내 결과를 확인했다. 두 요청 모두 `Host: api.example.test`를 사용했다. 일반 요청은 `200`이었고, `x-lab-block: 1`을 추가한 요청은 WAF의 `block-lab-header` 규칙에 일치해 `403`을 반환했다. [Web ACL과 ALB 연결](../infra/cluster/waf.tf)
