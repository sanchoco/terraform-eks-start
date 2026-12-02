# 워커 크기와 홈서버 클러스터 구성

## t3.medium보다 큰 워커는 Pod를 몇 개까지 받을까?

서울 리전 EC2 API에서 조회한 네트워크 사양에 현재 EKS의 기본 IPv4 계산식 `ENI 수 × (ENI당 IPv4 주소 수 − 1) + 2`를 적용했다. `t3.medium`은 17개, `t3.large`는 35개, `t3.xlarge`와 `t3.2xlarge`는 각각 58개다. 크기가 커져도 네트워크 인터페이스와 주소 한도가 같으면 Pod 한도도 같다. 이 수치는 시스템 Pod를 포함하며 실제 배치에는 CPU와 메모리도 필요하다. 프로젝트에 고정한 AWS provider 6.23.0은 관리형 노드 그룹의 `instance_types` 변경을 교체로 처리한다. [EKS 인스턴스 선택 및 Pod 한도](https://docs.aws.amazon.com/eks/latest/userguide/choosing-instance-type.html) · [provider 스키마](https://github.com/hashicorp/terraform-provider-aws/blob/v6.23.0/internal/service/eks/node_group.go#L84-L94)

## 기존 t3.medium과 t3.small을 한 클러스터에서 함께 쓸 수 있을까?

각 크기를 정확히 한 대씩 쓰려면 기존 medium 관리형 노드 그룹을 유지하고 small 전용 그룹을 하나 추가한다. 한 온디맨드 그룹의 `instance_types`에 두 크기를 나열하면 EKS가 앞의 유형부터 용량을 확보한다. 목록은 크기별 대수를 지정하지 않는다. 새 그룹은 기존 노드 IAM 역할과 프라이빗 서브넷을 재사용할 수 있다. ALB가 small 워커의 NodePort에도 직접 요청을 보내도록 하려면 새 그룹의 Auto Scaling 그룹도 기존 대상 그룹에 연결한다. [EKS 관리형 노드 그룹](https://docs.aws.amazon.com/eks/latest/userguide/managed-node-groups.html) · [현재 ALB 연결](../infra/cluster/alb.tf)

서울 리전 EC2 API에서 확인한 small은 2 vCPU, 2 GiB이며 현재 IPv4 구성의 Pod 한도는 11개다. 당시 medium 워커에는 Pod 12개가 실행 중이었다. 두 그룹의 총 한도 28개에서 기존 12개와 새 노드의 DaemonSet Pod 4개를 빼면 12자리가 남는다. small 추가로 순증하는 자리는 7개다. AWS Price List의 서울 Linux 온디맨드 단가는 시간당 0.026달러로 730시간 기준 18.98달러이며, 루트 EBS 비용은 별도다. [EKS Pod 한도 계산](https://docs.aws.amazon.com/eks/latest/userguide/choosing-instance-type.html) · [EC2 온디맨드 요금](https://aws.amazon.com/ec2/pricing/on-demand/)

## 홈서버와 EKS를 함께 쓰면 클러스터는 몇 개일까?

같은 컨트롤 플레인에 워커를 등록하면 하나의 클러스터가 된다. kubeconfig의 컨텍스트에는 접속할 클러스터·사용자·기본 네임스페이스를 지정한다. 하나의 클러스터에도 여러 컨텍스트를 만들 수 있다. [Kubernetes 컨텍스트](https://kubernetes.io/docs/concepts/configuration/organize-cluster-access-kubeconfig/)

홈서버 A와 B가 같은 K3s에 등록된 예시는 **단일 클러스터·다중 노드** 구성이다. 두 서버의 댓글 Pod로 요청을 나누는 동작은 **클러스터 내부 로드밸런싱**이라고 부른다. 집 K3s와 AWS EKS처럼 독립된 컨트롤 플레인이 각자의 노드와 배포 상태를 관리하면 **멀티 클러스터** 구성이다. 하나의 Argo CD에서 양쪽을 관리해도 클러스터는 두 개로 유지된다. [K3s 아키텍처](https://docs.k3s.io/architecture) · [Kubernetes SIG Multicluster](https://multicluster.sigs.k8s.io/)

| 구성 | Pod 배치를 결정하는 곳 | 학습할 수 있는 것 |
|---|---|---|
| 집의 두 머신으로 K3s 클러스터 하나 구성 | 홈 컨트롤 플레인이 두 머신에 배치 | 노드 등록, 스케줄링과 노드 장애 |
| 집의 머신을 EKS Hybrid Nodes 워커로 등록 | AWS의 EKS 컨트롤 플레인이 EC2와 집 워커에 배치 | 하이브리드 네트워크와 워크로드 배치 |
| 홈 K3s와 EKS를 각각 운영하고 자체 설치 Argo CD에 등록 | 홈과 EKS의 컨트롤 플레인이 각각 배치 | 두 환경에 같은 앱을 Git에서 배포 |

```mermaid
flowchart LR
  Git["Git 저장소"] -->|차트와 배포 값| CD["자체 설치 Argo CD"]
  CD -->|배포 명세| AWS["EKS API"]
  CD -->|배포 명세| Home["홈 K3s API"]
  AWS -->|스케줄링| EC2["EC2 워커"]
  Home -->|스케줄링| H["집 워커"]
```

독립 클러스터 두 개를 VPN으로 연결하면 서비스를 호출할 경로를 만들 수 있다. 각 클러스터의 스케줄러는 자기가 관리하는 워커 중에서 Pod를 배치한다. 집 워커까지 EKS의 후보로 쓰려면 Hybrid Nodes 등록과 VPC–홈 네트워크 연결, 겹치지 않는 주소 대역을 설계해야 하며 연결된 하이브리드 노드에는 vCPU 기준 요금이 붙는다. AWS 관리형 Argo CD의 배포 대상은 EKS이므로 일반 홈 K3s까지 관리할 때는 자체 설치 Argo CD가 적합하다. [K3s 구성](https://docs.k3s.io/architecture) · [EKS Hybrid Nodes](https://docs.aws.amazon.com/eks/latest/userguide/hybrid-nodes-overview.html) · [Argo CD의 외부 클러스터 등록](https://argo-cd.readthedocs.io/en/stable/getting_started/#5-register-a-cluster-to-deploy-apps-to-optional) · [EKS 관리형 Argo CD의 지원 범위](https://docs.aws.amazon.com/eks/latest/userguide/argocd-comparison.html)

## 채용 공고의 ‘멀티 클러스터 구축 경험’은 어떤 일을 가리킬까?

독립된 클러스터를 어떤 기준으로 나눌지 정하고, 새 클러스터를 재현 가능한 절차로 만들며, 공통 설정과 환경별 권한·배포 대상을 구성하는 일이다. 운영 경험까지 요구하는 공고라면 클러스터를 순차적으로 업그레이드하고 한쪽에서 생긴 장애를 관찰·복구한 경험도 살펴볼 수 있다. 테크에이스 공고에서는 멀티 클러스터 플랫폼 구축·운영과 GitOps 배포 경험을 각각 우대사항으로 두었고, InterSystems 공고에서는 클러스터 생성·업그레이드·패치·폐기 절차 설계를 구체적인 업무로 제시했다. [테크에이스 채용 공고](https://www.wanted.co.kr/wd/393975) · [InterSystems 채용 공고](https://job-boards.greenhouse.io/intersystems/jobs/7759127003)

이 프로젝트에서 확장할 수 있는 예는 홈 K3s와 AWS EKS를 각각 구축하고, 같은 이미지 digest를 공통 Helm 차트로 먼저 홈에 검증한 뒤 EKS에 승격하는 것이다. 두 환경의 배포 자격 증명을 분리하고 한 환경만 이전 버전으로 되돌려 보면 멀티 클러스터 배포·운영에서 무엇을 직접 확인했는지 설명할 수 있다.

## kubeadm은 홈서버 두 대를 묶을 때 무슨 일을 할까?

`kubeadm`은 Kubernetes 공식 클러스터 초기 구성 도구다. 홈서버 A에서 `kubeadm init`으로 컨트롤 플레인을 초기화하고, B에서 `kubeadm join`을 워커로 실행하면 두 머신이 한 클러스터에 속한다. 각 노드에서는 kubelet이 Pod 실행을 관리하고, 사용자는 kubectl로 API 서버에 배포나 조회를 요청한다. kubeadm 방식에서는 컨테이너 런타임과 Pod 네트워크 플러그인(CNI)을 별도로 준비한다. K3s를 선택한 경우에는 K3s 자체의 server/agent 등록 절차로 같은 구성을 만들 수 있다. [kubeadm으로 클러스터 만들기](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/) · [K3s 구조](https://docs.k3s.io/architecture)

## 홈서버 두 대로 K3s를 구성하면 댓글 요청도 컨트롤 플레인을 지날까?

같은 집 LAN에서 A는 K3s 서버 겸 워커, B는 에이전트이며 댓글 Pod는 B에 있다고 가정한다. 노트북의 `kubectl get pods`는 A의 Kubernetes API 서버(기본 TCP 6443)에 상태를 묻는다. 앱에 접근할 때는 Service를 어떻게 노출했는지가 경로를 결정한다. K3s 기본 구성에서는 Flannel의 VXLAN 네트워크가 노드 사이의 Pod 트래픽을 운반한다. [K3s 아키텍처](https://docs.k3s.io/architecture) · [K3s 네트워크](https://docs.k3s.io/networking/basic-network-options)

```mermaid
flowchart LR
    U["집 노트북"] -->|"kubectl · 6443"| API["서버 A의 Kubernetes API"]
    U -->|"GET /comments · 예시 NodePort 30081"| A["서버 A의 서비스 전달 규칙"]
    A -->|"노드 간 Pod 네트워크"| B["서버 B의 댓글 Pod · 8080"]
```

이 예시에서 NodePort를 열고 기본 `externalTrafficPolicy: Cluster`를 쓰면 A로 들어온 요청도 B의 준비된 Pod로 전달될 수 있다. 현재 댓글 차트는 `ClusterIP`이므로 같은 LAN에 있다는 이유만으로 노트북에서 서비스 IP를 바로 호출할 수 있는 구성은 아니다. LAN에서 계속 접근하려면 Ingress 등으로 앱의 입구를 만들 수 있다. 기본 K3s의 Traefik은 ServiceLB를 통해 80·443 포트를 사용한다. 개발 중 한 번 확인할 때는 `kubectl port-forward service/comments-api 8080:80`으로 Kubernetes API 연결을 통해 선택된 Pod에 임시 터널을 열 수 있다. [댓글 Service](../deploy/comments/templates/service.yaml) · [NodePort](https://kubernetes.io/docs/concepts/services-networking/service/#type-nodeport) · [K3s의 Traefik과 ServiceLB](https://docs.k3s.io/networking/networking-services) · [kubectl port-forward](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_port-forward/)

## 댓글 Pod가 두 개면 요청을 순서대로 나눌까?

노트북에서 노드 A의 IP를 지정하면 첫 도착지는 A다. 그 뒤 어느 댓글 Pod가 처리할지는 요청 경로에 따라 정해진다. 컨트롤 플레인은 Service의 라벨 선택자와 Pod 준비 상태에 따라 대상 목록인 EndpointSlice를 갱신한다. 댓글 Service에 직접 연결하는 NodePort 예시에서는 kube-proxy의 기본 iptables 규칙이 새 TCP 연결마다 후보를 무작위로 선택한다. HTTP 연결 하나를 재사용하면 여러 요청이 같은 Pod에서 처리될 수 있다. [Kubernetes Service 전달 규칙](https://kubernetes.io/docs/reference/networking/virtual-ips/#proxy-mode-iptables)

K3s의 Traefik Ingress를 사용하면 기본 설정에서 Traefik이 준비된 Pod IP로 HTTP 요청을 직접 전달한다. 기본 알고리즘은 가중 라운드로빈이며, 가중치가 같으면 요청을 고르게 순환시킨다. 배포 버전별 비율이 필요하면 Gateway API를 지원하는 구성에서 HTTPRoute의 두 Service에 가중치 9와 1을 줘 v1과 v2에 약 90%와 10%를 보낼 수 있다. 실제 댓글 차트는 복제본이 하나이므로 준비된 대상도 하나다. [Traefik Ingress의 백엔드 선택](https://doc.traefik.io/traefik/reference/routing-configuration/kubernetes/ingress/) · [Traefik 분산 방식](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/) · [Gateway API 가중치 분배](https://gateway-api.sigs.k8s.io/guides/traffic-splitting/)

## 댓글 API는 ClusterIP를 쓰고 Envoy는 NodePort를 쓰는 이유가 뭘까?

댓글 Pod가 교체돼도 같은 네임스페이스의 클라이언트는 `comments-api:80`으로 호출할 수 있다. 댓글 Service의 유형은 ClusterIP이며, 내부 DNS 이름이 가리키는 가상 IP와 포트가 준비된 댓글 Pod의 `8080`에 연결된다. NodePort는 이런 내부 접근에 더해 각 워커의 IP에서 같은 번호의 포트로 Service에 접근할 수 있게 한다. [댓글 Service](../deploy/comments/templates/service.yaml) · [Kubernetes Service 유형](https://kubernetes.io/docs/concepts/services-networking/service/#publishing-services-service-types)

이 실습의 공개 ALB는 워커를 대상으로 등록하고 사설 워커의 `30080`으로 요청을 보낸다. 이 NodePort의 대상은 Envoy 프록시다. Envoy는 댓글 HTTPRoute의 호스트와 경로에 맞는 요청을 댓글 Service가 가리키는 백엔드로 전달한다. 따라서 댓글 앱마다 워커 포트를 하나씩 할당할 필요가 없다. [ALB 대상 그룹](../infra/cluster/alb.tf) · [Envoy NodePort](../deploy/gateway/envoyproxy.yaml) · [댓글 HTTPRoute](../deploy/comments/templates/httproute.yaml)
