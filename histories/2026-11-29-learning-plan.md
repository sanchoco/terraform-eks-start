# 댓글 API로 배우는 EKS 배포

> **초기 설계 기록** · 아래는 RDS를 고려하던 시점의 학습 계획이다. 이후 비용을 고려해 로컬은 Docker의 DynamoDB Local, AWS는 Terraform으로 생성하는 DynamoDB 테이블로 변경했다. 현재 실습 기준은 [프로젝트 README](../README.md)에 있다.

**첫 목표는 Spring으로 댓글 한 건을 작성하고 조회하는 흐름을 로컬에서 확인하고, 테스트를 통과한 앱을 컨테이너로 실행하는 것이다.** 같은 두 요청을 EKS에서도 반복하고, 저장소를 비공개 RDS로 연결한다. 그다음에는 Java 코드를 바꾸고 Git에 올렸을 때 같은 주소에서 새 버전이 응답하도록 만든다. 두 과정이 익숙해지면 요청이 몇 번 들어왔고 얼마나 걸렸는지 그래프로 확인한다.

이 문서는 실습 계획이다. 가장 작은 단위인 Java 앱부터 직접 실행하고, 동작을 확인할 때마다 다음 구성 요소를 하나씩 붙인다.

## 댓글 API와 첫 테스트

| 요청 | 입력 | 기대 결과 |
| --- | --- | --- |
| `POST /comments` | JSON 본문의 `nickname`(닉네임)과 `content`(내용) | 댓글 한 건을 저장하고 `201 Created`를 반환한다. |
| `GET /comments` | 없음 | `200 OK`와 댓글 목록을 반환한다. 댓글이 없으면 빈 배열이다. |

JSON 필드명과 상태 코드는 실습을 위한 제안이다. 처음에는 프로세스 메모리에 저장하고 앱 인스턴스를 하나만 띄워도 된다. 재시작하면 댓글이 사라지는 현상은 나중에 RDS를 연결할 이유가 된다.

먼저 직접 POST 한 번, GET 한 번을 보내 닉네임과 내용이 그대로 돌아오는지 본다. 그다음 이 순서를 자동 테스트 하나로 옮긴다. 테스트는 매번 빈 저장소에서 시작하고 AWS 계정 없이 실행할 수 있어야 한다. 컨테이너를 띄운 뒤에도 같은 두 요청을 보내 포트 연결과 패키징을 확인한다.

## 모노레포에서 무엇을 나눌까?

한 저장소 안에서 **함께 빌드하고 검증할 파일**을 같은 디렉터리에 둔다. 시작할 때 필요한 구현 단위는 두 개다.

```text
저장소 루트
├── app/          Spring 소스, 테스트, 빌드 도구, Dockerfile
└── infra/        Terraform으로 관리할 AWS 인프라
```

`app/`의 결과물은 ECR에 올릴 이미지다. `infra/`의 결과물은 그 이미지를 저장하고 실행할 AWS 환경이다. Kubernetes 실습을 시작할 때 루트에 `deploy/`를 추가해 Deployment와 Service 등 앱 배포 설정을 둔다. 이후 Argo CD가 읽을 경로도 이곳이다. Jenkins에서는 `app/` 변경을 앱 테스트·이미지 빌드의 기준으로 삼으면, 이미지 버전을 기록한 `deploy/` 커밋이 같은 빌드를 반복하는 일을 피할 수 있다.

## 그림 1. API를 한 번 호출하면 어디를 지나갈까?

```mermaid
flowchart LR
    Client["내 컴퓨터"] -->|HTTPS| ALB["공개 ALB<br/>요청을 받을 입구"]
    ALB -->|준비된 Pod의 IP로 전달| Pod["EKS의 Java Pod<br/>요청 처리"]
    Pod -->|댓글 저장 또는 조회| DB[("비공개 RDS<br/>댓글 테이블")]
```

**Pod**는 Kubernetes가 앱 컨테이너를 실행하는 단위다. **Deployment**는 원하는 버전과 개수의 Pod가 실행되도록 관리한다. Pod가 교체되면 IP가 바뀔 수 있다. **Service**는 같은 앱의 Pod들을 라벨로 묶고 클러스터 안에서 쓸 고정된 이름을 제공한다.

밖에서 들어오는 요청에는 **Ingress**로 “이 경로는 이 Service로 보낸다”는 규칙을 적는다. AWS Load Balancer Controller가 규칙을 읽어 ALB와 전달 대상을 구성한다. 위 그림은 IP 대상 방식을 가정해 실제 요청이 ALB에서 Pod IP로 가는 모습을 그렸다. 공개할 대상은 학습용 API이며, DB와 관리 화면에는 별도의 내부 접근 경로를 쓴다. [AWS의 ALB와 Ingress 설명](https://docs.aws.amazon.com/eks/latest/userguide/alb-ingress.html)

## 그림 2. Java는 DB 비밀번호를 어떻게 받을까?

```mermaid
sequenceDiagram
    participant E as EKS 노드의 CSI 드라이버와 AWS 공급자
    participant I as EKS Pod Identity
    participant S as Secrets Manager
    participant J as Java 앱
    participant D as RDS
    E->>I: Pod의 ServiceAccount에 연결된 IAM 역할로 임시 자격 증명 요청
    I-->>E: AWS 호출에 쓸 임시 자격 증명
    E->>S: 앱 전용 시크릿 읽기
    S-->>E: DB 사용자 이름과 비밀번호
    Note over E,J: 컨테이너가 시작될 때 읽을 수 있도록 파일로 마운트
    J->>J: 파일을 읽어 DB 연결 설정 구성
    J->>D: DB 계정으로 로그인하고 댓글 작성·조회
```

여기에는 두 번의 권한 확인이 있다. AWS는 **이 Pod가 이 시크릿을 읽을 수 있는지** IAM 역할로 확인한다. 이후 RDS의 DB 엔진은 **그 DB 사용자가 댓글 테이블에 행을 추가하거나 조회할 수 있는지** 확인한다. 앱이 쓸 DB 계정을 먼저 만들고, 그 계정의 자격 증명을 Secrets Manager에 보관한다. [EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html)

**Secrets Manager는 계정 정보를 보관하고 전달한다. KMS는 그 값을 암호화하는 데 쓰는 키를 관리한다.** 같은 AWS 계정에서 하는 첫 실습은 Secrets Manager용 AWS 관리형 키를 사용한다. EC2 관리형 노드 그룹에서 Pod Identity Agent를 준비하고, 전용 ServiceAccount를 IAM 역할에 연결한다. Secrets Store CSI Driver와 AWS 공급자(ASCP)가 시크릿을 읽기 전용 파일로 제공한다. Java 쪽에서도 파일을 읽도록 설정해야 DB 연결까지 이어진다. [Secrets Manager 암호화](https://docs.aws.amazon.com/secretsmanager/latest/userguide/security-encryption.html) · [EKS에서 시크릿 마운트하기](https://docs.aws.amazon.com/eks/latest/userguide/manage-secrets.html)

## 그림 3. Git에 올린 변경은 어떻게 새 응답이 될까?

```mermaid
flowchart LR
    Code["Java 소스 변경"] --> CI["Jenkins<br/>테스트와 빌드"]
    CI -->|커밋별 이미지 게시| ECR["ECR<br/>컨테이너 이미지 저장소"]
    CI -->|새 이미지 버전 기록| Git["Git의 배포 설정"]
    Git -->|원하는 상태를 읽음| CD["Argo CD"]
    CD -->|Deployment 동기화| EKS["EKS"]
    EKS -->|새 Pod에 쓸 이미지 가져오기| ECR
```

Terraform은 이 흐름의 **실행 기반**인 네트워크, EKS, ECR, RDS, IAM을 준비한다. Jenkins는 소스 코드를 실행 가능한 이미지로 만들고, Argo CD는 Git에 기록한 버전과 클러스터 상태를 맞춘다. 예를 들어 ECR에 새 이미지가 올라간 뒤에도 Git이 이전 버전을 가리키면 Argo CD가 배포할 버전은 그대로다. 첫 실습에서는 배포 버전을 직접 바꿔 이 연결을 관찰하고, 그다음 Jenkins에 맡긴다. [Argo CD의 CI 연동 흐름](https://argo-cd.readthedocs.io/en/stable/user-guide/ci_automation/)

## 학습 순서

각 단계에서 **예상한 결과 → 실제로 관찰한 결과 → 그 이유**를 한 줄씩 기록한다. 아래의 완료 기준을 확인하면 다음 단계로 간다.

| 단계 | 내가 직접 해볼 일 | 무엇을 보면 끝났다고 할까? |
| --- | --- | --- |
| 1. 로컬 Java API | 로컬에서 댓글을 작성·조회하고, 같은 흐름을 검증하는 테스트를 작성한다. 테스트 통과 후 이미지로 빌드한다. | 실행 중인 컨테이너에 POST한 댓글이 GET 목록에 보인다. 로컬 빌드 도구로 테스트를 다시 실행해도 통과한다. |
| 2. 로컬 Kubernetes | 같은 이미지를 로컬 클러스터에 준비하고 Deployment와 Service를 작성한다. 포트 포워딩으로 호출한 뒤 Pod 하나를 교체해 본다. | 새 Pod 이름과 IP를 관찰하고, 포트 포워딩을 다시 연결한 뒤 같은 Service 이름으로 응답을 받는다. |
| 3. Terraform과 AWS 기반 | 리전과 예산을 정한다. VPC 안에 ALB용 공개 서브넷과 노드·DB용 사설 서브넷을 두 가용 영역에 걸쳐 그린다. 사설 노드가 이미지와 AWS API에 접근할 경로도 표시한다. Terraform의 변경 미리보기(plan)를 읽고 네트워크, ECR, EKS와 관리형 노드 그룹을 차례로 준비한다. | 내가 승인한 변경과 실제 리소스를 대조하고, EKS에서 노드가 Ready임을 확인한다. state가 어떤 AWS 리소스를 추적하는지 설명한다. |
| 4. EKS에서 내부 호출 | 직접 만든 이미지를 ECR에 올리고 EKS의 Deployment가 그 버전을 사용하게 한다. 로컬에서 익힌 Service와 포트 포워딩으로 확인한다. | 인터넷 공개 전에도 EKS 안의 앱에서 1단계와 같은 응답을 받는다. |
| 5. RDS와 자격 증명 | 비공개 RDS에 댓글 테이블을 준비하고 앱 전용 DB 사용자에게 댓글 작성·조회에 필요한 권한을 준다. DB 보안 그룹에서 앱이 사용하는 보안 그룹의 DB 포트 접근을 허용한다. 그림 2의 순서대로 시크릿과 역할을 연결한 뒤 두 API가 같은 DB 테이블에 쓰고 읽게 한다. | 비밀번호를 출력하지 않고도 마운트 성공 여부를 확인한다. 댓글을 작성하고 앱 Pod를 교체한 뒤에도 GET 목록에서 그 댓글을 찾는다. |
| 6. 외부 API | Load Balancer Controller를 준비하고 Ingress에서 API Service를 지정한다. 먼저 ALB 대상이 healthy인지 확인하고, 소유 도메인과 해당 도메인의 ACM 인증서를 연결해 HTTPS를 확인한다. | 포트 포워딩을 종료해도 내 컴퓨터에서 공개 주소로 테스트 댓글을 작성하고 조회한다. 도메인이 없으면 ALB DNS로 비민감 데이터의 HTTP 도달성까지만 기록하고 HTTPS는 별도 항목으로 남긴다. |
| 7. Jenkins와 Argo CD | Jenkins 실행 위치와 이미지 빌드 환경을 정하고 로컬과 같은 앱 테스트를 실행한다. 통과한 커밋만 이미지로 빌드해 ECR에 게시한다. EKS에 Argo CD를 설치하고 배포 설정의 Git 경로를 등록한다. 이미지 버전을 수동으로 바꿔 동기화를 확인한 뒤 그 변경도 Jenkins에서 기록하게 한다. | 테스트가 실패한 커밋에서 이미지 게시와 배포 버전 갱신이 멈춘다. 수정 후 소스 커밋, ECR 이미지 태그, 배포 커밋, 실행 중인 Pod의 이미지를 대조하고 외부에서 댓글 작성·조회를 확인한다. |
| 8. 모니터링 | Java 앱이 요청 수와 처리 시간을 메트릭으로 제공하게 한다. Prometheus가 내부에서 주기적으로 수집하도록 연결하고 Grafana에서 조회한다. | 일정 횟수만큼 API를 호출한 뒤 해당 경로의 요청 수 증가와 응답 시간 변화를 그래프에서 찾는다. |

### 실습을 시작하고 마칠 때

AWS 단계에 들어가기 전에 EKS 제어 영역, EC2 노드, RDS, ALB와 NAT 게이트웨이 등 선택한 구성의 리전별 예상 비용과 실습 종료 시점을 적는다. 앱의 DB 비밀번호는 Git·빌드 로그·Terraform state에 값이 남지 않는 경로로 입력한다. Terraform의 `sensitive` 표시는 화면 출력을 가려도 일반 인수로 전달한 값이 state에 저장될 수 있다. [Terraform의 민감 정보 처리](https://developer.hashicorp.com/terraform/language/manage-sensitive-data)

실습을 끝낼 때는 보존할 데이터와 스냅샷을 먼저 결정한다. Argo CD가 Ingress를 다시 만들지 않도록 Git의 원하는 상태부터 정리하고, 컨트롤러가 ALB를 삭제한 것을 확인한 뒤 클러스터와 네트워크를 정리한다. 마지막으로 AWS에 남은 DB 스냅샷, 볼륨, NAT 게이트웨이, 공인 IP 등을 확인한다.
