# Terraform을 곁들인 Amazon EKS 운영 실습

Docker에 익숙하고, 현업에서 Argo CD로 Kubernetes 환경에 애플리케이션을 배포하고 운영한 경험이 있다. 이번 실습의 목표는 **그 배포 환경을 처음부터 직접 구축하고, 코드 변경이 실제 서비스에 반영되기까지의 과정을 내 손으로 재현하는 것**이다.

익숙한 Spring 댓글 API 구현과 로컬 테스트, 컨테이너화는 AI에 맡긴다. 나는 Terraform으로 EKS를 구성하고, Jenkins가 테스트한 커밋의 이미지를 ECR에 게시한 뒤 Argo CD가 해당 버전을 배포하도록 CI/CD를 연결한다. 소스 커밋부터 실행 중인 Pod까지 직접 추적하면서, 배포가 멈췄을 때 어느 단계부터 확인할지 설명할 수 있는 수준까지 이해를 다지고자 한다.

## 디렉토리 구조

```text
.
├── app/                 # Spring 댓글 API와 로컬 실행용 Dockerfile·Compose 설정
│   ├── src/main/        # 댓글을 작성·조회하고 DynamoDB에 접근하는 Java 코드
│   └── src/test/        # DynamoDB Local을 사용하는 댓글 API 통합 테스트
├── infra/               # AWS 리소스를 생성하는 Terraform 구성
│   ├── data/            # 댓글을 저장하는 DynamoDB 테이블
│   ├── registry/        # 댓글 앱 이미지를 보관하는 프라이빗 ECR 저장소
│   └── cluster/         # EKS와 워커 노드, 네트워크, IAM, ALB·WAF
├── deploy/              # Kubernetes에 적용하는 Helm 차트와 배포 설정
│   ├── comments/        # 댓글 앱의 Deployment, Service, HTTPRoute를 정의하는 Helm 차트
│   ├── environments/    # dev에 배포할 이미지 digest와 라우팅 설정
│   ├── gateway/         # Envoy Gateway 설치와 공유 NodePort·상태 검사 경로 설정
│   ├── jenkins/         # Jenkins 설치와 영구 볼륨·빌드용 ServiceAccount 설정
│   ├── monitoring/      # EKS에 설치할 Prometheus 차트 버전과 실습용 수집·보관 설정
│   └── argocd/          # Argo CD 설치 설정과 dev 댓글 Application 템플릿
├── Jenkinsfile          # 댓글 앱을 테스트하고 이미지를 빌드해 ECR에 게시하는 파이프라인
├── docs/                # EKS 운영 복습 가이드와 외부 요청 라우팅 실습 문서
├── histories/           # 학습 질문, 설계 결정, 검증 결과를 날짜별로 정리한 기록
├── .githooks/           # 커밋·푸시 전에 금지 파일과 시크릿을 검사하는 Git 훅
└── tests/               # 가짜 데이터로 Git 훅의 차단 동작을 확인하는 테스트
```

## 구현 단계

**6단계 모두 완료.** Jenkins와 Argo CD로 댓글 앱을 배포하고 Prometheus와 Grafana로 요청 수와 응답 시간을 확인했다. AWS Secrets Manager의 값을 교체한 뒤에는 기존 댓글 Pod가 이전 환경 변수를 유지하고 새 Pod에서 새 값을 받는 것까지 검증했다.

| 단계 | 구현자 | 상태 | 작업 내용 | 완료 기준 |
| --- | --- | --- | --- | --- |
| 1. 댓글 API와 컨테이너 | AI | **완료** | Spring 댓글 작성·조회 API를 구현하고 DynamoDB Local [통합 테스트 2개](app/src/test/java/dev/eks/comments/CommentsApiTest.java)를 작성했다. Docker 이미지와 Compose로 앱을 실행했다. | 테스트가 통과하고 호스트 앱을 컨테이너로 교체한 뒤에도 같은 댓글이 조회된다. [검증 기록](histories/2026-11-29-comments-api.md) |
| 2. Terraform과 EKS | 본인 | **완료** | Terraform으로 댓글 테이블, EKS 네트워크와 관리형 노드 그룹, 프라이빗 ECR을 구성하고 댓글 이미지를 EKS에 배포했다. | 워커가 `Ready`이고 CoreDNS가 `Running`이며, ECR 이미지로 실행한 댓글 Pod가 HTTP 요청에 응답한다. [워커·CoreDNS](histories/2026-11-30-eks.md#워커-노드-등록-후-coredns-상태) · [Pod 응답](histories/2026-11-30-eks.md#댓글-pod의-첫-http-응답) |
| 3. DynamoDB와 외부 API | 본인 | **완료** | EKS Pod Identity로 댓글 앱에 DynamoDB 접근 권한을 부여하고, 공개 ALB(HTTP 80)에 WAF를 연결해 댓글 요청을 Envoy Gateway로 전달했다. | 공개 주소로 작성한 댓글이 Pod 교체 후에도 조회된다. 일반 요청은 `200`, WAF 차단 헤더를 추가한 요청은 `403`을 반환한다. [Pod 교체](histories/2026-12-01-gateway-api.md#댓글-pod-교체-후-재조회) · [WAF 검증](histories/2026-12-01-gateway-api.md#공개-alb에서-waf-허용과-차단-확인) |
| 4. Jenkins와 Argo CD | 본인 | **완료** | Jenkins에 8Gi PVC를 연결하고, 전용 ServiceAccount로 테스트·JAR 빌드·ECR 게시를 수행했다. Jenkins가 dev 이미지 digest를 Git에 기록하면 Argo CD가 댓글 앱을 자동 배포한다. 실습 브랜치에서 테스트 1개를 실패시키자 이미지 게시 전에 빌드가 끝났고 기존 dev 배포가 유지됐다. [빌드와 실패 검증](histories/2026-12-02-jenkins.md#테스트-실패-시-이미지-게시와-배포-중단-확인) · [Argo CD 동기화](histories/2026-12-02-argocd.md#자동-동기화-이후-남은-replicaset) | Jenkins가 테스트에 성공한 커밋의 이미지를 ECR에 게시하고, Argo CD가 Git에 기록된 digest의 이미지를 배포한다. 테스트가 실패하면 게시 전에 멈춘다. |
| 5. Prometheus와 Grafana | 본인 | **완료** | 댓글 ServiceMonitor를 연결하고 Grafana 대시보드에 성공한 조회 수와 최근 5분 평균 응답 시간 패널을 구성했다. 검증 시점에 두 패널의 쿼리가 각각 28건과 약 20.25ms를 반환했다. [검증 기록](histories/2026-12-03-monitoring.md#댓글-대시보드-두-패널-검증) | Prometheus가 댓글 API 지표를 수집하고, Grafana에서 테스트 호출에 따른 요청 수와 응답 시간을 확인할 수 있다. |
| 6. Secrets Manager와 환경 변수 | 본인 | **완료** | External Secrets Operator(ESO)가 AWS의 값을 `comments-runtime` Secret으로 동기화했다. 같은 이미지로 롤아웃한 뒤 `COMMENTS_DEMO_TOKEN`의 버전 표시가 기존 Pod에서는 `previous`, 새 Pod에서는 `v2`인 것을 확인했다. [검증 기록](histories/2026-12-03-secrets-manager.md#6-5-완료--새-pod에서-교체된-값-확인) | ESO가 Kubernetes Secret을 동기화한다. 값을 교체하면 기존 댓글 Pod는 이전 값을, 새 Pod는 새 값을 받는지 원문 출력 없이 확인한다. |

## 타임라인

- **2026-12-03** — 댓글 지표를 Grafana로 확인하고 시크릿 교체 후 새 Pod가 새 값을 받는 동작을 검증해 5·6단계를 완료했다. EKS·ECR·DynamoDB를 정리한 뒤 마지막으로 남은 Jenkins EBS 볼륨을 삭제하고 AWS CLI로 확인해 실습을 종료했다. [모니터링 검증](histories/2026-12-03-monitoring.md) · [시크릿 주입 실습](histories/2026-12-03-secrets-manager.md) · [종료 검증](histories/2026-12-03-teardown.md)

- **2026-12-02** — Jenkins 빌드 Pod의 전용 ServiceAccount와 공개 댓글 조회를 검증했고, Argo CD가 Jenkins의 dev digest 갱신 커밋 `5b5204e`를 자동 배포해 `Synced / Healthy`가 됐다. 실습 브랜치의 테스트를 실패시키자 ECR 게시 전에 빌드가 끝났고 Git과 EKS의 배포 digest가 그대로여서 4단계를 완료했다. [설치 스크립트](histories/2026-12-02-argocd.md#jenkins와-envoy-gateway-설치-스크립트) · [빌드 생략](histories/2026-12-02-jenkins.md#앱-변경이-없을-때-jenkins-빌드-생략-확인) · [자동 배포](histories/2026-12-02-argocd.md#자동-동기화-이후-남은-replicaset) · [실패 검증](histories/2026-12-02-jenkins.md#테스트-실패-시-이미지-게시와-배포-중단-확인)

- **2026-12-01** — 공개 ALB와 Envoy Gateway에서 댓글을 작성하고 Pod 교체 후 같은 댓글을 조회했으며, WAF 허용(`200`)과 차단(`403`), AWS provider 전환 후 세 Terraform 루트의 변경 0건을 확인했다. EKS의 Jenkins에서 댓글 앱 JAR를 생성했고, 로컬 kind에서 통합 테스트 2개와 OCI 이미지 빌드에 성공했으며, EKS에서 댓글 빌드용 ServiceAccount와 IAM 역할 연결을 확인했다. [Pod 교체 후 조회](histories/2026-12-01-gateway-api.md#댓글-pod-교체-후-재조회) · [WAF 검증](histories/2026-12-01-gateway-api.md#공개-alb에서-waf-허용과-차단-확인) · [Jenkins 실행과 권한 설정](histories/2026-12-01-jenkins.md) · [인증 전환 검증](histories/2026-12-01-aws-login.md)

- **2026-11-30** — 두 가용 영역의 서브넷 라우팅과 워커·CoreDNS 상태를 검증하고, 프라이빗 ECR의 이미지로 배포한 댓글 API에서 Pod Identity를 통해 DynamoDB에 댓글을 쓰고 읽었다. 댓글 Pod를 내부 Service에 연결하고, 공개 서브넷 태그와 IAM 권한을 준비한 뒤 AWS Load Balancer Controller를 배포해 `1/1 Ready`를 확인했다. [네트워크 검증 기록](histories/2026-11-30-network.md#공개-alb용-서브넷-태그-확인) · [ECR 검증 기록](histories/2026-11-30-terraform-blocks.md#댓글-이미지-저장소-생성-확인) · [댓글 작성·조회 기록](histories/2026-11-30-eks.md#eks에서-댓글-작성과-조회) · [Service 검증 기록](histories/2026-11-30-eks.md#댓글-service와-endpointslice-확인) · [컨트롤러 배포 기록](histories/2026-11-30-network.md#댓글-pod가-하나여도-왜-공개-alb를-쓸까)

- **2026-11-29** — 공개 저장소의 Git 훅과 댓글 API 통합 테스트를 검증하고, 호스트 앱을 컨테이너로 교체한 뒤에도 기존 댓글이 조회되는 것을 확인했다. Terraform으로 서울 리전에 DynamoDB `comments` 테이블을 생성하고, 테이블 상태가 `ACTIVE`이며 후속 plan의 변경이 0건임을 확인했다. [Git 훅 기록](histories/2026-11-29-project-scope.md) · [앱 실행 기록](histories/2026-11-29-comments-api.md) · [Terraform 실습 기록](histories/2026-11-29-terraform-guide.md)

## 댓글 API 설계

| 요청 | 입력 | 응답 |
| --- | --- | --- |
| `POST /comments` | JSON 본문에 닉네임(`nickname`, 최대 80자)과 내용(`content`, 최대 2,000자) | `201 Created`와 생성한 댓글의 `id`, `nickname`, `content`. 누락 또는 공백 입력은 `400` |
| `GET /comments` | 없음 | `200 OK`와 댓글 목록. 비어 있으면 `[]` |

## 로컬에서 실행하기

Docker Compose, JDK 21, Maven 3.9 환경에서 아래 명령을 실행한다. `mvn package`는 실행 중인 DynamoDB Local에 테스트 전용 테이블을 만들어 실제 HTTP 요청을 검증하고, 테스트를 통과한 JAR을 생성한다. Docker는 그 JAR을 이미지에 복사한다.

```sh
cd app
docker compose up -d --wait dynamodb
mvn package
docker compose up -d --build api
curl -i -H 'Content-Type: application/json' \
  -d '{"nickname":"demo","content":"첫 댓글"}' http://127.0.0.1:8080/comments
curl -sS http://127.0.0.1:8080/comments
```

호스트 앱에서 컨테이너로 교체하는 실습은 `mvn package` 직후 `java -jar target/comments.jar --spring.profiles.active=local --server.address=127.0.0.1`로 시작한다. 다른 터미널에서 댓글을 POST하고 응답의 `id`를 기록한다. 호스트 앱만 종료한 뒤 위의 `docker compose up -d --build api`와 GET을 실행해 같은 ID를 찾는다. API 컨테이너가 이미 실행 중이면 호스트 앱 실행 전에 `docker compose stop api`로 포트를 비운다.

DB는 기본적으로 호스트의 `127.0.0.1:8000`, API 컨테이너에서는 `http://dynamodb:8000`으로 접근한다. 테이블 이름은 `COMMENTS_TABLE`(기본 `comments`), 로컬 엔드포인트는 `DYNAMODB_ENDPOINT`로 변경할 수 있다. 앱만 재시작하면 댓글이 유지된다. 이 실습에서는 DynamoDB Local을 메모리 모드로 실행하므로 DB 자체를 재시작하거나 `docker compose down`으로 종료하면 테스트 데이터가 사라진다.

AWS 배포 시에는 `local` 프로필을 해제하고 리전과 테이블 이름을 전달한다. 앱은 SDK 기본 자격 증명 경로를 사용한다. Terraform으로 생성한 테이블의 파티션 키는 문자열 `id`이며, 댓글 작성은 `PutItem`, 전체 목록 조회는 `Scan`을 사용한다.

## 목표 아키텍처

**로컬 실습**에서는 Docker에 DynamoDB Local을 띄우고 댓글 테이블을 준비한다. Spring 앱의 AWS SDK에는 로컬 엔드포인트와 테스트용 자격 증명을 지정한다. 앱을 호스트에서 실행할 때는 호스트에 공개한 포트로, 앱도 컨테이너로 실행할 때는 같은 Docker 네트워크의 DB 서비스 이름으로 접속한다. 첫 확인은 댓글 한 건을 POST하고 앱만 재시작한 뒤 GET에서 같은 닉네임과 내용을 찾는 것이다. 이 시나리오를 Jenkins에서도 실행할 통합 테스트로 사용한다. [AWS의 DynamoDB Local 안내](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/DynamoDBLocal.DownloadingAndRunning.html)

**AWS 배포**에서는 Terraform으로 관리형 DynamoDB 테이블을 생성한다. 로컬과 AWS 테이블은 같은 기본 키 구조를 사용하며 각각 독립된 데이터를 보관한다.

```mermaid
flowchart LR
    Client["외부 클라이언트"] -->|HTTPS| ALB["공유 공개 ALB · AWS WAF"]
    ALB -->|공통 대상 그룹| NP["사설 워커의 공통 NodePort"]
    NP -->|프록시 Service| Proxy["EKS 안의 Envoy 프록시"]
    Route["댓글 HTTPRoute"] -.->|규칙을 읽음| EG["Envoy Gateway 컨트롤러"]
    EG -.->|설정 반영| Proxy
    Proxy -->|"comments-api의 준비된 대상"| Pod["EKS의 Spring 앱"]
    Pod -->|AWS SDK로 댓글 저장·조회| DB[("DynamoDB 댓글 테이블")]
    ID["EKS Pod Identity"] -->|앱 IAM 역할의 임시 자격 증명| Pod
    Source["앱 소스 변경"] -->|테스트·빌드| CI["Jenkins"]
    CI -->|이미지 게시| ECR["ECR"]
    CI -->|이미지 버전 갱신| Git["Git 배포 설정"]
    Git -->|변경 감지| CD["Argo CD"]
    CD -->|원하는 버전 배포| Pod
    ECR -->|이미지 제공| Pod
```

실행 중인 댓글 앱은 Pod Identity로 IAM 역할의 임시 자격 증명을 받아 DynamoDB에 요청한다. Terraform은 공개 ALB의 HTTP 리스너, 리전 WAF 연결, 워커 Auto Scaling 그룹의 대상 그룹 연결을 관리한다. 현재 외부 호출은 HTTP 80으로 검증했고, 그림의 HTTPS는 후속 단계다. Envoy Gateway 컨트롤러가 공유 Gateway와 앱별 HTTPRoute를 읽어 Envoy 프록시에 설정을 반영한다. 프록시 Service는 공통 NodePort로 받고, 댓글 HTTPRoute는 기존 ClusterIP Service인 `comments-api:80`을 가리킨다. [WAF 규칙](infra/cluster/waf.tf) · [EKS Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-id-how-it-works.html) · [서브넷 배치와 전환 순서](docs/gateway-api-lab.md)

간헐적인 실습 트래픽을 가정해 DynamoDB 테이블은 읽기·쓰기 요청량에 따라 과금되는 온디맨드 방식(`PAY_PER_REQUEST`)으로 구성했다. 예산에는 테이블 저장 공간과 EKS 등 주변 인프라 비용도 포함한다. [DynamoDB 온디맨드 용량](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/on-demand-capacity-mode.html)

## 배포 이미지 버전 관리

Argo CD의 `comments-api` Application은 `main` 브랜치의 `deploy/comments` 차트와 `deploy/environments/dev.yaml`을 읽는다. 현재 Jenkins는 소스 커밋 SHA를 태그로 붙여 테스트한 이미지를 ECR에 게시하고, ECR에서 조회한 digest를 빌드 로그에 출력한다. 첫 dev 배포에서는 이 값을 `deploy/environments/dev.yaml`에 수동으로 반영해 `f63244e`로 커밋했다. ECR 저장소 URI는 클러스터를 구성할 때 환경별로 한 번 지정하고, 배포 시 URI와 Git의 digest를 합쳐 `<ECR 저장소 URI>@sha256:<digest>`를 만든다. 실습에서는 Terraform 출력값을 Application 템플릿의 `image.repository`에 주입했다. [댓글 Application 템플릿](deploy/argocd/applications/comments-dev.yaml.tmpl) [Argo CD의 Helm 파라미터](https://argo-cd.readthedocs.io/en/stable/user-guide/helm/#helm-parameters)

현재 EKS의 댓글 Application에는 자동 동기화가 켜져 있다. Jenkins는 마지막 성공 빌드와 비교해 `app/`과 `Jenkinsfile`에 변경이 없으면 테스트와 이미지 게시를 건너뛴다. Jenkins가 GitHub App으로 dev 이미지 digest를 갱신했고, Argo CD가 해당 커밋을 동기화해 댓글 앱을 배포했다. [dev 이미지 갱신과 감지](histories/2026-12-02-jenkins.md#dev-이미지-갱신과-argo-cd의-변경-감지)

## 내 AWS 환경에서 재사용하기

설계 목표는 각자가 자신의 계정에서 **소스 수정 없이 설정만으로** 같은 실습을 진행하는 것이다. 앱은 테이블 이름과 로컬 DynamoDB 주소를 실행 설정으로 받고, EKS에서는 Pod Identity로 인증한다. Jenkins와 Argo CD에는 각자 사용하는 Git 저장소와 ECR 정보를 설정한다.

현재 EKS 실습은 서울 리전(`ap-northeast-2`)의 기본 VPC와 연결된 인터넷 게이트웨이를 사용한다. 처음 구성할 때는 `subnets`에 지정한 네 개의 CIDR이 기본 VPC 범위 안에 있고 기존 서브넷과 겹치지 않는지 확인한다. 환경에 맞게 조정할 입력은 클러스터의 변수 파일에서 확인할 수 있다. [변수 정의](infra/cluster/variable.tf)

로컬 설정은 `.env`, Terraform의 개인 입력은 `*.tfvars`, 임의 이름의 비공개 파일은 `.local/` 아래에 둔다. 공유용 설정 예시는 `.env.example`, `local.auto.tfvars.example`처럼 구분하고 가상 값으로 작성한다. Terraform 상태·저장한 plan과 DynamoDB Local의 댓글 데이터도 Git 제외 대상이다. 공개할 문서·로그 발췌·스크린샷에는 테스트 데이터를 사용하고, 커밋 전에는 `git diff --cached`로 실제 공개될 변경을 확인한다. Git 제외 규칙은 이미 추적 중인 파일에도 들어갈 수 있는 민감한 값까지 검사해 주지는 않는다. [저장소 제외 규칙](.gitignore) · [Git 공식 문서](https://git-scm.com/docs/gitignore)

EKS에 접속한 뒤 Envoy Gateway는 `bash deploy/gateway/install.sh <kube-context>`로 설치한다. Jenkins를 처음 설치할 때는 EBS CSI 드라이버와 `jenkins` 네임스페이스를 준비하고, 그 네임스페이스에 관리자 로그인 정보가 담긴 `jenkins-admin-login` Secret을 먼저 만든다. 그런 다음 `bash deploy/jenkins/install.sh <kube-context>`를 실행한다. 두 설치 스크립트는 저장소 루트에서 실행한다. [Envoy Gateway 설치 스크립트](deploy/gateway/install.sh) · [Jenkins 설치 설정](deploy/jenkins/values.yaml) · [Jenkins 설치 스크립트](deploy/jenkins/install.sh)

### 내 PC에서 EKS 관리 API에 접속하기

외부 PC의 `kubectl`은 EKS 공개 엔드포인트에 접속한다. `public_access_cidrs`는 여기에 연결할 수 있는 출발지 IP 목록이다. 워커 노드는 같은 Kubernetes API에 사설 엔드포인트로 접속한다. 두 경로 모두 API 요청을 실행하려면 적절한 인증과 권한이 필요하다. [EKS 엔드포인트 접근 설정](https://docs.aws.amazon.com/eks/latest/userguide/config-cluster-endpoint.html)

```mermaid
flowchart LR
    PC["내 PC의 kubectl"] -->|"허용한 공인 IPv4 /32 · HTTPS"| PUB["EKS 공개 엔드포인트"]
    NODE["사설 서브넷의 워커"] -->|"VPC 내부"| PRIV["EKS 사설 엔드포인트"]
    PUB --> API["Kubernetes API"]
    PRIV --> API
```

| 파일 | 역할 |
| --- | --- |
| [infra/cluster/local.auto.tfvars.example](infra/cluster/local.auto.tfvars.example) | 저장소에 공유하는 문서용 IPv4 예시 |
| `infra/cluster/local.auto.tfvars` | 각자의 실제 공인 IP를 입력하는 로컬 파일. Terraform이 자동으로 읽으며 Git에서 제외된다. |
| [infra/cluster/variable.tf](infra/cluster/variable.tf) | `public_access_cidrs`를 문자열 목록으로 받고, 한 개 이상 입력했는지 검사한다. |
| [infra/cluster/eks.tf](infra/cluster/eks.tf) | `vpc_config.public_access_cidrs`에 입력값을 연결하고 공개·사설 접속을 활성화한다. |

**1. AWS 인증과 내 공인 IP 확인.** AWS CLI v2, Terraform, `kubectl`을 준비하고 저장소 루트에서 실행한다. Terraform은 AWS CLI와 같은 로그인 세션을 사용한다. 아래 예시는 `default` 프로필을 사용하며, 다른 프로필을 쓰면 첫 줄의 이름만 바꾼다. 기존 클러스터에 접속할 때는 해당 클러스터에 접근 권한이 있는 IAM 사용자 또는 역할로 로그인한다. [AWS CLI 콘솔 로그인](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-sign-in.html)

```sh
export AWS_PROFILE=default
export AWS_REGION=ap-northeast-2
aws login --profile "$AWS_PROFILE"  # 콘솔 로그인 세션을 시작하거나 갱신할 때
aws sts get-caller-identity >/dev/null && echo "AWS 인증 성공"
curl -4 -fsS https://checkip.amazonaws.com
```

**2. 허용 목록 작성.** 처음 한 번 예시 파일을 복사한다. 로컬 파일이 이미 있으면 그 파일을 편집한다.

```sh
test -e infra/cluster/local.auto.tfvars || cp infra/cluster/local.auto.tfvars.example infra/cluster/local.auto.tfvars
git check-ignore -v infra/cluster/local.auto.tfvars
```

로컬 파일의 `public_access_cidrs = ["203.0.113.7/32"]`에서 문서용 IP를 1단계 결과로 바꾼다. `/32`는 IPv4 주소 하나를 허용한다는 뜻이다. 집·회사·VPN을 오가며 출구 IP가 바뀌면 이 파일을 갱신하고 아래 plan과 apply를 반복한다. 실제 IP는 plan과 state에도 들어가므로 공개 기록에는 예시 값을 사용한다.

**3. Terraform 설정 적용.** 처음 클론했으면 `init`으로 provider를 준비한다. 기존 클러스터의 IP만 변경할 때는 해당 클러스터를 관리하던 state로 실행하고, plan에서 `public_access_cidrs`의 변경 범위를 확인한다.

```sh
terraform -chdir=infra/cluster init
terraform -chdir=infra/cluster validate
terraform -chdir=infra/cluster plan -out=cluster.tfplan
```

예상한 변경을 확인한 뒤 `terraform -chdir=infra/cluster apply cluster.tfplan`으로 적용한다. 첫 생성 시 EKS, NAT 게이트웨이, 워커 EC2 등의 요금이 발생한다. [실습 비용과 중단 방법](histories/2026-11-30-eks.md)

6단계 학습과 EKS 클러스터 운영을 종료했다. 세 Terraform state는 비어 있고, Jenkins가 쓰던 8 GiB EBS 볼륨도 삭제를 확인했다. 실습 시크릿은 30일 복구 기간으로 삭제 예약 상태다. [종료 검증 기록](histories/2026-12-03-teardown.md) · [볼륨 삭제 절차](docs/teardown-plan.md#남은-jenkins-ebs-볼륨-삭제)

**4. kubeconfig 등록과 접속 확인.** `update-kubeconfig`는 로컬 kubeconfig에 API 주소와 인증 방법을 등록하고 현재 컨텍스트를 선택한다. 다음 두 조회는 `eks-lab-dev`를 명시해 실습 클러스터로 요청을 보낸다. [AWS의 kubectl 연결 안내](https://docs.aws.amazon.com/eks/latest/userguide/create-kubeconfig.html)

```sh
aws eks update-kubeconfig --name eks-lab-dev --region "$AWS_REGION" --profile "$AWS_PROFILE" --alias eks-lab-dev
kubectl --context eks-lab-dev get nodes
kubectl --context eks-lab-dev get pods -n kube-system -l k8s-app=kube-dns
```

기본 구성의 완료 기준은 워커 한 대가 `Ready`이고 CoreDNS Pod 두 개가 각각 `1/1 Running`인 것이다. 접속이 타임아웃되면 현재 공인 IP와 적용된 허용 목록을 확인한다. `Unauthorized` 또는 `Forbidden`이면 선택한 AWS 프로필의 로그인 상태와 그 IAM 주체의 클러스터 접근 권한을 확인한다. [실제 검증 기록](histories/2026-11-30-eks.md)

### 커밋·푸시 전 검사

새로 클론한 환경에는 Git, Python 3, Gitleaks v8이 필요하다. macOS에서는 `brew install gitleaks`로 설치할 수 있다. 저장소 루트에서 `git config --local core.hooksPath .githooks`를 한 번 실행해 훅을 활성화한다. 검증에 사용한 Gitleaks 버전은 8.30.1이다. [Gitleaks 설치 안내](https://github.com/gitleaks/gitleaks#installing)

- **커밋 전**에는 Git 인덱스에 포함된 경로를 루트 `.gitignore`와 대조하고, 스테이징된 변경 내용을 Gitleaks로 검사한다. 강제로 추가한 금지 파일과 공개 문서에 붙여 넣은 토큰도 검사 대상이다.
- **푸시 전**에는 갱신할 원격 ref마다 새로 전달될 커밋의 파일 경로와 변경 내용을 검사한다. 새 브랜치나 태그는 대상 커밋의 조상까지 검사한다. 검사 도구를 실행할 수 없거나 이력이 불완전하면 푸시를 중단한다.
- **재검증**은 `python3 tests/guardrails.py`로 실행한다. 임시 Git 저장소와 로컬 bare 원격에서 가짜 토큰과 빈 상태 파일의 차단 여부, 안전한 변경의 통과 여부를 확인한다. 로컬 훅의 보호 범위는 훅을 활성화한 클론이다.
