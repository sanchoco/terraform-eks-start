# Terraform으로 만든 EKS 복습 가이드북

**워커가 0대인데 `kubectl get pods`는 왜 응답했을까?** 이 실습에서 처음 조회했을 때 노드는 0대였고 CoreDNS Pod 두 개는 `Pending`이었다. 관리형 노드 그룹을 추가하자 노드 한 대가 `Ready`가 되고 CoreDNS 두 개가 각각 `1/1 Running`이 됐다. 이 변화를 설명할 수 있으면 EKS의 두 부분을 이해한 것이다. [실제 관찰 기록](../histories/2026-11-30-eks.md)

처음 복습할 때는 1~3장의 그림을 보고 연결을 자기 말로 설명해 본다. 클러스터를 켜 둔 날에는 4장의 명령으로 예상을 확인한다. 5장은 장애가 났을 때, 6장은 구성을 바꾸거나 실습을 쉬기 전에 펼쳐 보면 된다. 마지막 문제는 AWS에 접속하지 않아도 풀 수 있다.

## 1. 무엇을 만들었고, 무엇이 먼저 필요한가?

AWS가 운영하는 **컨트롤 플레인**은 Kubernetes API를 제공하고 원하는 상태를 기록한다. 그 안의 스케줄러가 Pod를 어느 노드에 배치할지 결정한다. **워커 노드**는 등록된 EC2 인스턴스다. 노드의 `kubelet`이 자신에게 배정된 Pod를 관찰하고 컨테이너 런타임을 통해 실행한다. 그래서 컨트롤 플레인의 `ACTIVE`와 워커의 `Ready`는 서로 다른 질문에 대한 답이다.

```mermaid
flowchart TD
    V["기존 기본 VPC"] -->|"주소 공간 제공"| S["두 가용 영역의 사설 서브넷"]
    S -->|"컨트롤 플레인과 VPC 연결"| CP["EKS 클러스터"]
    CR["클러스터 IAM 역할과 정책"] -->|"클러스터 운영 권한"| CP
    CP -->|"등록할 클러스터 이름"| NG["관리형 노드 그룹"]
    S -->|"EC2를 배치할 후보 위치"| NG
    NR["노드 IAM 역할과 정책 3개"] -->|"노드가 쓸 권한"| NG
    NG -->|"EC2 한 대 기동"| N["워커 노드"]
    N -->|"배정된 Pod 실행"| P["CoreDNS Pod 두 개"]
```

| 리소스 | 이 저장소에서 한 선택 | 바꿀 때 먼저 볼 점 |
| --- | --- | --- |
| VPC, 인터넷 게이트웨이(IGW) | 계정에 있는 기본 VPC와 연결된 IGW를 `data`로 조회한다. | 다른 계정·리전에도 기본 VPC와 IGW가 있는지 확인한다. [VPC 조회](../infra/cluster/vpc.tf) · [IGW와 라우팅](../infra/cluster/routes.tf) |
| 서브넷, 라우팅 테이블 | 두 가용 영역에 공개 2개, 사설 2개를 만들고 각각 라우팅 테이블을 연결한다. | CIDR이 겹치지 않아야 한다. 사설 서브넷에는 노드·Pod와 EKS 네트워크 인터페이스가 쓸 여유 IP가 필요하다. [서브넷 입력](../infra/cluster/variable.tf) · [EKS 네트워크 요구사항](https://docs.aws.amazon.com/eks/latest/userguide/network-reqs.html) |
| NAT 게이트웨이, EIP, S3 엔드포인트 | `public-a`의 NAT 하나에 공인 IPv4(EIP) 하나를 연결한다. S3 게이트웨이 엔드포인트는 사설 라우팅 테이블에 연결한다. | 두 사설 서브넷의 일반 인터넷 통신이 같은 NAT에 의존한다. [NAT](../infra/cluster/nat.tf) · [S3 엔드포인트](../infra/cluster/endpoints.tf) |
| EKS 클러스터 | `eks-lab-dev`가 클러스터 역할과 두 사설 서브넷을 참조한다. EKS가 이 서브넷에 네트워크 인터페이스를 만들어 관리형 컨트롤 플레인과 VPC를 연결한다. | 클러스터 생성, 내 PC의 API 접속, 워커 등록을 각각 확인한다. [클러스터 정의](../infra/cluster/eks.tf) |
| 관리형 노드 그룹 | `eks-lab-workers`에 `t3.medium` 한 대를 요청한다. 두 사설 서브넷이 배치 후보다. | 노드 한 대가 내려가면 이 실습의 Pod가 동시에 실행 자리를 잃는다. 서브넷을 두 개 지정해도 워커 대수는 한 대다. [노드 그룹 정의](../infra/cluster/nodes.tf) |
| DynamoDB | `infra/data`가 댓글 테이블을 별도 Terraform state로 관리한다. | 클러스터를 정리해도 테이블의 수명은 독립적이다. 앱이 테이블에 접근할 권한은 후속 단계다. [테이블 정의](../infra/data/dynamodb.tf) |

**어디까지가 EKS 자체의 요구사항일까?** 이 구성의 클러스터 생성에는 VPC, 서로 다른 가용 영역의 서브넷 두 개 이상, 클러스터 IAM 역할이 필요하다. 관리형 노드 그룹은 그다음에 추가한 실행 환경이다. NAT와 S3 엔드포인트는 사설 노드에서 외부 서비스와 ECR 이미지에 접근하기 위해 선택한 경로다. DynamoDB는 댓글 앱의 요구사항이다. [클러스터 네트워크 요구사항](https://docs.aws.amazon.com/eks/latest/userguide/network-reqs.html) · [클러스터 역할](https://docs.aws.amazon.com/eks/latest/userguide/cluster-iam-role.html)

**Terraform은 연결을 어떻게 알까?** `nodes.tf`의 `cluster_name = aws_eks_cluster.eks.name`을 읽으면 클러스터가 먼저 필요하다는 관계가 보인다. `node_role_arn` 참조로는 역할이 존재한다는 것까지만 알 수 있다. 그래서 노드 그룹에 `depends_on`을 두고, 그 역할에 정책 3개가 연결될 때까지 기다린다. 클러스터에는 클러스터 역할의 정책 연결만 같은 방식으로 지정했다. 폴더 안에서 파일 이름을 읽는 순서가 생성 순서를 정하지 않는다. [IAM 정의](../infra/cluster/iam.tf) · [Terraform의 의존성](https://developer.hashicorp.com/terraform/language/meta-arguments/depends_on)

## 2. 같은 사설 서브넷인데 왜 요청마다 경로가 다를까?

패킷의 **출발지와 목적지**를 먼저 정한다. 이 그림에서 워커가 사설 서브넷에 있어도 내 PC는 공개 관리 API에 접속할 수 있다.

```mermaid
flowchart LR
    PC["내 PC의 kubectl"] -->|"HTTPS · 허용한 공인 IP"| PUB["EKS 공개 엔드포인트"]
    PUB --> API["Kubernetes API"]
    W["사설 서브넷의 워커"] -->|"VPC 내부"| PRIV["EKS 사설 엔드포인트"]
    PRIV --> API
    W -->|"ECR API·레지스트리 요청"| NAT["public-a의 NAT"]
    NAT --> IGW["인터넷 게이트웨이"]
    IGW --> ECR["ECR 공개 엔드포인트"]
    W -->|"같은 리전의 S3 목적지"| EP["S3 게이트웨이 엔드포인트"]
    EP --> S3["ECR 이미지 레이어를 저장한 S3"]
```

- **PC에서 관리 API로.** `local.auto.tfvars`의 `public_access_cidrs`에는 현재 인터넷 출구의 공인 IPv4를 `/32`로 넣는다. VPN을 켜면 출구가 달라질 수 있다. 허용 목록은 네트워크 통과 여부를 결정하고, 로그인한 사용자가 Pod를 조회할 수 있는지는 별도 권한으로 결정한다. 실제 IP, kubeconfig, plan, state는 로컬에 보관한다. [개인 설정 예시](../infra/cluster/local.auto.tfvars.example) · [README의 접속 절차](../README.md#내-pc에서-eks-관리-api에-접속하기)
- **워커에서 외부로.** 사설 라우팅 테이블의 `0.0.0.0/0`은 NAT로, NAT가 있는 공개 서브넷의 기본 경로는 IGW로 이어진다. S3 목적지에는 더 구체적인 엔드포인트 경로가 선택된다. 이 덕분에 ECR 이미지의 레이어를 내려받을 때 직접 S3 버킷을 만들 필요가 없다. [실습 라우팅](../infra/cluster/routes.tf) · [ECR 이미지와 S3 경로](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html)
- **외부 사용자에서 댓글 API로 · 예정.** Terraform으로 만든 ALB가 WAF에서 허용한 요청을 사설 워커의 공통 NodePort로 전달한다. 이 포트 뒤의 Envoy 프록시가 호스트·경로를 보고 댓글 Service의 백엔드로 전달한다. Envoy Gateway 컨트롤러는 HTTPRoute를 읽어 프록시에 설정을 반영한다. ALB에서는 워커 대상의 상태를, Kubernetes에서는 앱 경로의 연결 상태를 확인한다. [Gateway API 실습 가이드](gateway-api-lab.md)

서브넷 이름의 `public`은 사람을 위한 표기다. 공개 경로를 만드는 것은 그 서브넷에 연결한 라우팅 테이블의 IGW 경로다. 라우팅이 목적지 방향을 정하면 보안 그룹은 해당 리소스에 허용할 연결을 정한다. DNS는 호스트 이름을 어느 주소로 해석할지 결정한다. 따라서 사설 API 접속을 진단할 때는 VPC의 DNS 해석과 클러스터 보안 그룹의 HTTPS 허용도 살핀다. [EKS 엔드포인트와 DNS](https://docs.aws.amazon.com/eks/latest/userguide/cluster-endpoint.html)

## 3. 같은 계정 안에서 왜 IAM 역할이 여러 개일까?

역할을 읽을 때 **누가 맡는가 → 맡은 뒤 무슨 일을 하는가** 순으로 본다. 신뢰 정책의 `sts:AssumeRole`은 임시 자격 증명을 받는 동작이고, 연결된 권한 정책은 그 자격으로 실행할 AWS 작업을 정한다. [IAM 학습 기록](../histories/2026-11-30-iam.md)

| 주체 | 필요한 일 | 확인할 곳 |
| --- | --- | --- |
| 내 PC에서 명령을 실행하는 사람 | Terraform으로 AWS 리소스를 관리하고, 허용된 Kubernetes 작업을 실행한다. | AWS 프로필의 로그인 상태, kubeconfig의 컨텍스트, 해당 IAM 주체의 클러스터 권한을 차례로 본다. `kubectl auth can-i`는 Kubernetes가 허용한 작업을 확인한다. |
| EKS 서비스 | 클러스터 역할을 맡아 운영에 필요한 AWS API를 호출한다. | `eks_role`의 신뢰 대상은 `eks.amazonaws.com`, 연결 정책은 `AmazonEKSClusterPolicy`다. |
| 워커 EC2 | 노드를 운영하고 ECR 이미지를 가져온다. VPC CNI가 Pod IP를 할당한다. | `node_role`의 신뢰 대상은 `ec2.amazonaws.com`이다. 이 IPv4 실습은 노드 운영·ECR pull·CNI 권한을 노드 역할에 연결했다. CNI 권한은 추후 `aws-node` 전용 역할로 분리할 수 있다. [AWS 노드 역할](https://docs.aws.amazon.com/eks/latest/userguide/create-node-role.html) |
| 댓글 앱의 Pod | DynamoDB의 댓글 테이블에 `PutItem`과 `Scan`을 요청한다. | 앱의 namespace·ServiceAccount에 연결된 IAM 역할로 AWS SDK가 임시 자격 증명을 받는다. 실습에서는 댓글을 작성한 뒤 같은 ID를 조회해 이 경로를 확인했다. [앱의 실제 호출](../app/src/main/java/dev/eks/comments/CommentsController.java) · [댓글 작성·조회 기록](../histories/2026-11-30-eks.md#eks에서-댓글-작성과-조회) |

**이미지를 받는 데 성공한 Pod가 댓글 저장에는 실패할 수 있을까?** 그렇다. 이미지 다운로드는 워커 역할로 이미 끝난 작업이고, 실행된 Java 앱의 DynamoDB 호출에는 앱의 자격 증명이 쓰인다. 오류가 발생한 시점과 호출 주체를 먼저 찾으면 확인할 IAM 정책이 좁혀진다.

## 4. 5분 실습 — API에서 실행 중인 Pod까지 따라가기

실습 클러스터가 켜져 있고 README 절차대로 AWS 프로필과 `eks-lab-dev` 컨텍스트를 준비한 상태에서 실행한다. 아래는 조회 명령이다. 실행 전에 **노드가 1대일 때 CoreDNS Pod 두 개의 `NODE` 열이 어떻게 보일지** 예상해 본다.

```sh
aws eks describe-cluster --region ap-northeast-2 --name eks-lab-dev --query cluster.status --output text
aws eks describe-nodegroup --region ap-northeast-2 --cluster-name eks-lab-dev --nodegroup-name eks-lab-workers --query nodegroup.status --output text
kubectl --context eks-lab-dev get nodes -L topology.kubernetes.io/zone
kubectl --context eks-lab-dev -n kube-system get pods -l k8s-app=kube-dns -o wide
kubectl --context eks-lab-dev -n kube-system get daemonset aws-node kube-proxy
```

| 관찰 | 이 결과로 알 수 있는 것 |
| --- | --- |
| AWS 클러스터와 노드 그룹 상태가 각각 `ACTIVE` | AWS가 두 리소스를 운영 중이다. 다음 줄에서 Kubernetes에 노드가 실제 등록됐는지 확인한다. |
| 노드 1대가 `Ready`, 가용 영역 열에 한 곳이 표시됨 | 워커 한 대가 등록돼 상태를 보고한다. 두 서브넷 중 어느 영역에 배치됐는지도 볼 수 있다. |
| CoreDNS 두 줄이 각각 `1/1 Running`, `NODE`가 같음 | 클러스터 내부 이름을 해석하는 DNS Pod 두 개가 한 워커에서 준비됐다. 복제본 수가 2여도 두 Pod는 같은 노드 장애의 영향을 받는다. |
| `aws-node`와 `kube-proxy`의 `DESIRED`·`READY`가 각각 1 | 노드마다 실행하는 구성 요소가 준비됐다. `aws-node`는 Pod 네트워크와 IP 할당을, `kube-proxy`는 Service 트래픽 전달 규칙을 담당한다. [EKS 네트워크 구성 요소](https://docs.aws.amazon.com/eks/latest/userguide/eks-networking-add-ons.html) |

## 5. 장애가 나면 어디부터 볼까?

| 증상 | 가장 먼저 볼 증거 | 결과에 따른 다음 확인 |
| --- | --- | --- |
| AWS CLI는 되는데 `kubectl`은 타임아웃 | 현재 네트워크의 출구 IPv4와 적용한 공개 접근 CIDR | 일치하면 kubeconfig의 대상 클러스터와 공개 엔드포인트 설정을 본다. 사설 전용이라면 PC에서 VPC로 가는 경로가 필요하다. |
| `kubectl`이 `Unauthorized` 또는 `Forbidden` 반환 | 전자는 AWS 세션·토큰·클러스터 인증 매핑, 후자는 현재 주체가 요청한 작업을 수행할 권한 | `kubectl --context eks-lab-dev auth can-i list pods -n kube-system`으로 범위를 좁힌다. 클러스터가 사용하는 인증 모드에 맞춰 접근 설정을 본다. [EKS 클러스터 접근 관리](https://docs.aws.amazon.com/eks/latest/userguide/access-entries.html) |
| 노드 그룹을 만들었는데 등록된 노드가 없음 | `describe-nodegroup`의 `health.issues`와 목표 대수 | EC2가 시작됐는지부터 본다. 시작했다면 노드 역할, 서브넷 여유 IP, 보안 그룹, DNS와 클러스터 API 연결을 확인한다. |
| CoreDNS 또는 앱 Pod가 `Pending` | Pod의 `Events`와 `Node` 배정 여부 | `FailedScheduling`이면 노드 수·CPU/메모리 요청량·배치 제약을 본다. 노드 배정 후 `FailedCreatePodSandBox`가 보이면 CNI 상태·IP 여유를 본다. |
| `ImagePullBackOff` | Pod 이벤트에 나온 이미지 주소와 상세 오류 | 태그·digest가 실제 ECR에 있는지 확인한다. 접근 거부면 노드의 pull 권한, 타임아웃이면 ECR과 S3 경로를 따라간다. |
| 앱이 실행됐다가 `CrashLoopBackOff` | 직전 컨테이너 로그와 종료 이유 | 앱 설정·의존 서비스·메모리 제한을 살핀다. 이후 앱 배포에서는 readiness probe와 Service의 준비된 대상도 확인한다. [Kubernetes Pod 진단](https://kubernetes.io/docs/tasks/debug/debug-application/debug-running-pod/) |

아래 명령은 첫 번째 CoreDNS Pod를 골라 상세 조건과 이벤트를 읽는다. 다른 워크로드를 조사할 때는 namespace와 라벨을 바꾼다. 컨테이너가 재시작했다면 같은 이름으로 `kubectl --context eks-lab-dev -n kube-system logs "$DNS_POD" --previous`를 실행해 직전 로그를 본다.

```sh
DNS_POD=$(kubectl --context eks-lab-dev -n kube-system get pods -l k8s-app=kube-dns -o jsonpath='{.items[0].metadata.name}')
kubectl --context eks-lab-dev -n kube-system describe pod "$DNS_POD"
```

## 6. 변경·확장·중단 전에 무엇을 예측해야 할까?

**Terraform 변경.** 저장소 루트에서 `terraform -chdir=infra/cluster state list`로 Terraform 주소를 보고, `terraform -chdir=infra/cluster plan`에서 그 주소에 어떤 작업을 하려는지 읽는다. 이 저장소에서 `aws_iam_role.node_role`은 Terraform 주소이고 `eks_node_role`은 AWS의 실제 역할 이름이다. 기존 리소스의 코드 주소를 바꿀 때는 `moved`로 연결할 수 있다. 클러스터 역할의 실제 이름을 바꿨을 때는 ARN까지 바뀌어 클러스터 자체가 `must be replaced`가 됐다. plan 요약의 개수뿐 아니라 어느 속성에 `forces replacement`가 붙었는지 본다. [실제 plan 비교](../histories/2026-11-30-iam.md) · [Terraform 주소 변경](https://developer.hashicorp.com/terraform/language/modules/develop/refactoring)

**용량.** `desired_size`는 유지할 EC2 대수이고 `min_size`와 `max_size`는 조절할 범위다. 현재 값은 모두 1이다. 최댓값만 3으로 바꿔도 목표는 여전히 1이다. HPA는 지표를 보고 앱의 복제본을 늘린다. 기존 노드에 새 Pod가 들어갈 자리가 없으면, Cluster Autoscaler를 구성한 환경에서 노드를 추가해 그 Pod를 수용할 수 있는지 판단한다. [EKS 노드 그룹 크기](https://docs.aws.amazon.com/eks/latest/APIReference/API_NodegroupScalingConfig.html) · [Kubernetes 노드 자동 확장](https://kubernetes.io/docs/concepts/cluster-administration/node-autoscaling/)

**버전 업데이트.** 먼저 현재 Kubernetes 버전과 지원 종료 일정, 제거 예정 API, CoreDNS·VPC CNI·kube-proxy의 호환 버전을 확인한다. 컨트롤 플레인은 마이너 버전 한 단계씩 올리고 워커와 부가 구성 요소도 호환되는 버전으로 맞춘다. 단계마다 4장의 조회를 반복한다. 워커가 한 대뿐인 실습에서는 교체 중 실행할 공간이 있는지도 확인한다. [EKS 업그레이드 절차](https://docs.aws.amazon.com/eks/latest/userguide/update-cluster.html)

**실습 중단.** 잠깐 쉴 때 `min_size=0`, `desired_size=0`, `max_size=1`을 적용하면 워커가 종료되고 시스템 Pod도 실행 자리를 잃는다. 클러스터 API, NAT 게이트웨이, EIP는 남는다. 2026-11-30 서울 실습의 세 항목 고정비는 당시 표준 지원 기준 시간당 약 $0.164였다. 장기간 쉴 때는 `terraform -chdir=infra/cluster plan -destroy`로 먼저 삭제 범위를 검토한다. 클러스터를 삭제하면 Kubernetes 객체도 사라진다. 공개 경로를 만든 뒤에는 워커가 0대여도 Terraform으로 만든 ALB·WAF 비용이 계속된다. 장기 중단 시 공개 리소스의 삭제 범위와 영구 볼륨의 데이터 보존도 확인한다. 별도 state의 `infra/data`가 관리하는 댓글 테이블은 따로 판단한다. [비용 산정 근거와 제외 항목](../histories/2026-11-30-eks.md) · [EKS 정리 절차](https://docs.aws.amazon.com/eks/latest/userguide/delete-cluster.html)

## 7. 다음 실습은 지금 만든 것에 어떻게 연결될까?

댓글 Service에 포트 포워딩해 댓글을 작성하고 DynamoDB에서 같은 댓글을 읽는 경로를 검증했다. 이어서 Envoy 프록시로 포트 포워딩해 댓글 HTTPRoute의 호스트별 200·404와 ALB 상태 검사에 사용할 `/healthz`의 200 응답을 확인했다. 다음 실습은 워커의 고정 NodePort를 검증한 뒤 Terraform으로 공유 ALB와 WAF를 연결하는 것이다. [댓글 작성·조회 기록](../histories/2026-11-30-eks.md#eks에서-댓글-작성과-조회) · [Gateway API 실습 가이드](gateway-api-lab.md)

```mermaid
flowchart LR
    D["Deployment"] -->|"이미지와 복제본 수 선언"| RS["ReplicaSet"]
    RS -->|"원하는 수만큼 유지"| P["댓글 Pod"]
    S["Service"] -->|"라벨로 선택한 준비된 대상으로 전달"| P
```

Pod가 교체되면 IP가 바뀔 수 있다. Service는 일정한 이름과 주소를 제공하고, EndpointSlice에는 선택된 Pod의 주소와 준비 상태가 기록된다. 새 버전 배포 후 응답이 끊기면 Deployment의 롤아웃 상태와 Service의 준비된 대상을 차례로 본다. GitOps 단계에서 이전 버전으로 복구할 때는 Git의 이미지 digest를 검증된 이전 값으로 되돌리고 Argo CD 동기화와 롤아웃 결과를 확인한다. [Kubernetes Deployment](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/) · [Kubernetes Service](https://kubernetes.io/docs/concepts/services-networking/service/)

후속 실습의 완료 기준은 다음과 같다.

| 다음 단계 | 스스로 확인할 결과 |
| --- | --- |
| ECR과 첫 배포 | 게시한 이미지의 digest를 Deployment에 지정하고 실제 실행 중인 컨테이너의 이미지 ID를 대조한다. 먼저 포트 포워딩으로 앱에 요청해 Pod까지의 경로를 검증한다. |
| Pod Identity와 DynamoDB | 앱 전용 역할로 댓글 하나를 작성한다. Pod 교체 뒤 같은 댓글을 조회해 데이터의 수명이 Pod와 독립적임을 확인한다. |
| 외부 API | Envoy 프록시 Service와 공개 주소에 같은 Host·경로로 GET을 보낸다. 공개 호출만 실패하면 WAF 판정과 ALB의 워커 대상 상태, NodePort 보안 그룹과 상태 검사 경로를 확인한다. 내부 호출도 실패하면 HTTPRoute가 올바른 Gateway에 연결됐는지, 호스트·경로와 댓글 Service 포트가 일치하는지 확인한다. |
| Jenkins와 Argo CD | Jenkins가 테스트 후 이미지를 ECR에 게시한다. 첫 실습에서는 배포할 digest를 Git에 직접 기록하고, 이후 그 갱신을 Jenkins로 자동화한다. Argo CD가 Git 변경을 반영하면 커밋 하나에서 실행 중인 이미지까지 추적한다. |
| Prometheus와 Grafana | 댓글 API에 일정 횟수 요청을 보낸 뒤 요청 수·지연 시간·오류 지표를 확인한다. 앱 지표와 노드 자원 지표를 함께 보면서 지연 원인을 좁힌다. |

## 책을 덮고 풀어보기

1. `kubectl get pods`가 성공했는데 CoreDNS가 `Pending`이다. 어느 부분까지 정상임을 확인했고, 다음에 어떤 명령을 실행할까?
2. 집에서는 접속했는데 회사 VPN을 켠 뒤 타임아웃이 난다. 먼저 확인할 IP는 무엇이며, 어디에 반영할까?
3. 워커가 이미지를 내려받았는데 댓글 쓰기에 `AccessDenied`가 난다. 어느 역할의 어떤 작업을 확인할까?
4. 사설 서브넷 두 개에 워커 한 대가 있다. CoreDNS Pod 두 개가 서로 다른 가용 영역에 있다고 말할 수 있을까?
5. `max_size`만 3으로 올리면 노드가 몇 대가 될까? 반대로 목표 대수를 0으로 내리면 어떤 과금 항목이 남을까?

<details>
<summary>답과 확인 근거</summary>

1. 관리 API에 도달했고 조회 권한도 있다. `kubectl --context eks-lab-dev get nodes`로 등록·준비 상태를 확인한 뒤, Pod 이벤트에서 실제 대기 이유를 읽는다.
2. VPN을 거쳐 인터넷에 나갈 때 보이는 공인 IPv4다. 본인의 `local.auto.tfvars`에 필요한 `/32`를 반영하고 클러스터 plan을 확인해 적용한다.
3. 댓글 Pod의 ServiceAccount에 연결할 앱 역할, 대상 테이블 ARN, `dynamodb:PutItem` 허용 여부를 확인한다. 이미 내려받은 이미지의 pull 권한은 워커 역할에 있다.
4. 관찰한 실습은 워커가 한 대라 두 Pod의 `NODE`가 같다. 가용 영역에 걸친 가용성을 확보하려면 실제 워커 배치와 Pod 분산 조건을 함께 설계해야 한다.
5. 목표 대수가 1이고 별도의 확장 동작이 없으면 1대다. 이 실습에서 목표를 0으로 내리려면 최솟값도 0으로 바꾼다. EKS 컨트롤 플레인, NAT 게이트웨이와 공인 IPv4의 시간 요금은 계속 발생한다.

</details>
