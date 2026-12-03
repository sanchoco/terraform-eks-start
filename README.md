# Terraform을 곁들인 Amazon EKS 운영 실습

현업에서 Docker와 Argo CD로 애플리케이션을 배포·운영한 경험을 바탕으로, **Terraform으로 EKS를 처음부터 구축하고 코드 변경부터 새 Pod 배포까지 직접 연결하는 것**이 목표다. 익숙한 Spring 댓글 API 구현과 컨테이너화는 AI에 맡기고 Kubernetes에 집중한다. 외부 요청이 댓글 Pod에 도달하는 경로를 따라가며 Grafana로 응답 시간을 관찰하고, 배포가 멈췄을 때 원인을 스스로 찾는 연습을 한다.

## 구현 단계

| 단계 | 구현자 | 상태 | 작업 내용과 검증 결과 |
| --- | --- | --- | --- |
| 1. 댓글 API와 컨테이너 | AI | **완료** | DynamoDB Local로 통합 테스트 2개를 통과했다. 호스트 앱을 컨테이너로 교체한 뒤에도 같은 댓글 ID를 조회했다. [테스트 코드](app/src/test/java/dev/eks/comments/CommentsApiTest.java) |
| 2. Terraform과 EKS | 본인 | **완료** | 두 가용 영역에 서브넷과 관리형 워커를 구성했다. 워커 `Ready`와 CoreDNS `Running`을 확인하고 프라이빗 ECR 이미지로 댓글 Pod를 띄웠다. |
| 3. DynamoDB와 외부 API | 본인 | **완료** | Pod Identity로 댓글을 저장하고 ALB와 Envoy를 통해 다시 읽었다. 정상 조회는 `200`, WAF 차단 조건이 있는 요청은 `403`이었다. |
| 4. Jenkins와 Argo CD | 본인 | **완료** | Jenkins가 테스트한 이미지의 digest를 Git에 기록하면 Argo CD가 자동 배포했다. 테스트를 실패시키자 이미지 게시 전에 멈췄고 기존 배포가 유지됐다. |
| 5. Prometheus와 Grafana | 본인 | **완료** | 댓글 ServiceMonitor로 요청 지표를 수집했다. 대시보드의 조회 수·응답 시간 쿼리를 Prometheus에서 대조해 누적 28건, 최근 5분 평균 약 20.25ms를 확인했다. |
| 6. Secrets Manager와 환경 변수 | 본인 | **완료** | External Secrets Operator(ESO)가 AWS 값을 Kubernetes Secret에 동기화했다. 값을 교체한 뒤 같은 이미지로 새 Pod를 띄워 환경 변수가 갱신되는 시점을 확인했다. |

| EKS에서 실행한 워크로드 | Grafana에서 본 댓글 요청 |
| --- | --- |
| [![EKS 콘솔의 워커 노드 2대와 Pod 20개](screenshot/aws-eks-cluster-main-screen.png)](screenshot/aws-eks-cluster-main-screen.png) | [![성공한 댓글 조회 수, 최근 5분 평균 응답 시간, 댓글 작성 성공·실패를 표시한 대시보드](screenshot/grafana-dashboard-screen.png)](screenshot/grafana-dashboard-screen.png) |
| 촬영 시점의 클러스터 구성. [Pod 목록](screenshot/aws-eks-cluster-workload-screen.png) · [Deployment 목록](screenshot/aws-eks-cluster-deployment-screen.png) | 위쪽은 조회 횟수와 응답 시간, 아래쪽은 댓글 작성 결과다. [대시보드 정의](deploy/monitoring/dashboards/comments-api.json) |

## 타임라인

### 2026-12-03 · 관측, 시크릿 교체, 실습 종료

- 로컬·EKS에서 댓글 호출 전후 `/actuator/prometheus`의 조회 횟수 비교
- ServiceMonitor 배포 후 Prometheus의 댓글 수집 대상 상태 점검
- 댓글 조회·작성 지표를 보여주는 Grafana 대시보드 구축, 재설치용 JSON을 Git에 보관 [지표 검증](histories/2026-12-03-monitoring.md)
- Secrets Manager 값 교체 후 기존 Pod는 이전 값 유지, 새 Pod는 갱신된 환경 변수로 기동 [시크릿 교체 실험](histories/2026-12-03-secrets-manager.md)
- EKS·ECR·DynamoDB 정리 후 마지막 Jenkins EBS 볼륨까지 AWS CLI로 삭제 확인 [종료 검증](histories/2026-12-03-teardown.md)

### 2026-12-02 · 커밋에서 자동 배포까지

- Jenkins 빌드 Pod의 전용 ServiceAccount 점검, ECR 이미지와 dev 배포의 digest 대조
- Jenkins에 GitHub App 자격 증명을 연결해 `dev.yaml`의 이미지 digest 갱신 자동화
- Argo CD가 배포 커밋을 자동 동기화하고 댓글 앱이 `Synced / Healthy`에 도달 [동기화 기록](histories/2026-12-02-argocd.md#자동-동기화-이후-남은-replicaset)
- 배포 설정만 바뀐 커밋은 앱 빌드 생략
- 실습 브랜치에서 테스트 실패 유도 후 ECR 게시 중단과 기존 dev 이미지 유지 검증 [실패 실험](histories/2026-12-02-jenkins.md#테스트-실패-시-이미지-게시와-배포-중단-확인)

### 2026-12-01 · 공개 요청 경로와 Jenkins 빌드

- AWS Load Balancer Controller를 정리하고 Terraform 관리 ALB와 Envoy Gateway로 공개 경로 전환 [라우팅 결정](histories/2026-12-01-gateway-api.md)
- ALB의 `/healthz` 검사 통과, Pod 교체 후 공개 API에서 같은 댓글 ID 재조회
- WAF 차단 헤더 유무에 따른 댓글 API 응답 비교(일반 요청 `200`, 차단 요청 `403`)
- EKS Jenkins에서 JAR 생성, 로컬 kind에서 통합 테스트와 이미지 빌드 성공 [Jenkins 실행 기록](histories/2026-12-01-jenkins.md)
- Terraform AWS provider 갱신 후 기본 로그인 세션으로 인증, 세 루트 모두 plan 변경 0건 [인증 오류와 해결](histories/2026-12-01-aws-login.md)

### 2026-11-30 · 워커 등록과 첫 댓글 Pod

- 기본 VPC의 두 가용 영역에 공개·사설 서브넷 배치, 인터넷 게이트웨이·NAT 경로 구성 [서브넷과 라우팅](histories/2026-11-30-network.md)
- 워커 등록 후 노드는 `Ready`, 대기 중이던 CoreDNS Pod는 `Running`으로 전환 [워커 등록 전후](histories/2026-11-30-eks.md#워커-노드-등록-후-coredns-상태)
- 프라이빗 ECR 이미지를 Helm으로 배포해 댓글 Pod의 첫 HTTP 응답 수신
- Pod Identity로 DynamoDB 쓰기·읽기 검증, 내부 Service의 EndpointSlice에서 댓글 Pod 식별 [앱과 DB 연결](histories/2026-11-30-eks.md#eks에서-댓글-작성과-조회)
- 공개 서브넷 태그와 IAM 권한 설정 후 AWS Load Balancer Controller 배포 완료

### 2026-11-29 · 로컬 API와 첫 AWS 리소스

- 커밋·푸시 훅 구성 후 가짜 시크릿과 금지 파일 차단 테스트 통과 [가드레일 검증](histories/2026-11-29-project-scope.md)
- Spring 댓글 API와 DynamoDB Local 연동, 빈 목록·작성 후 조회·공백 닉네임 거부 통합 테스트
- 호스트 앱을 컨테이너로 교체한 뒤 같은 ID의 댓글 재조회 [컨테이너 교체 실험](histories/2026-11-29-comments-api.md)
- Terraform으로 `comments` 테이블 생성 후 AWS 상태 `ACTIVE`, 후속 plan 결과 `No changes` [첫 Terraform 적용](histories/2026-11-29-terraform-guide.md)

## 디렉토리 구조

```text
.
├── app/                    # Spring 댓글 API, DynamoDB Local 통합 테스트, Dockerfile·Compose
├── infra/                  # 각각 state를 갖는 Terraform 루트
│   ├── data/               # DynamoDB 테이블과 Secrets Manager 시크릿
│   ├── registry/           # 프라이빗 ECR 저장소
│   └── cluster/            # EKS, 워커, 네트워크, IAM, ALB·WAF
├── deploy/                 # Kubernetes에 적용할 차트, 설치 스크립트와 매니페스트
│   ├── comments/           # 댓글 앱 Helm 차트와 HTTPRoute·ServiceMonitor·ExternalSecret
│   ├── environments/       # dev 이미지 digest와 환경별 Helm 값
│   ├── gateway/            # Envoy Gateway, 공통 NodePort, 상태 검사 경로
│   ├── jenkins/            # Jenkins 설치 값, StorageClass, 빌드용 ServiceAccount
│   ├── argocd/             # Argo CD 설치 값과 댓글 Application 템플릿
│   ├── monitoring/         # Prometheus·Grafana 설치 값과 댓글 대시보드
│   └── external-secrets/   # ESO 설치와 댓글 네임스페이스의 SecretStore
├── Jenkinsfile             # 테스트, 이미지 빌드·게시, Git의 dev digest 갱신
├── screenshot/             # 운영 당시 EKS·Jenkins·Argo CD·Grafana 화면
├── docs/                   # EKS 복습, 라우팅, 인프라 종료 가이드
├── histories/              # 날짜별 질문, 설계 결정, 관찰 결과
├── .githooks/              # 공개 저장소의 금지 파일·시크릿 검사
└── tests/                  # Git 훅의 커밋·푸시 차단 테스트
```

## 아키텍처

### 댓글 API 요청 경로와 데이터 저장

```mermaid
flowchart LR
    Client["외부 클라이언트"] -->|"HTTP 80"| ALB["공개 ALB · AWS WAF"]
    ALB -->|"워커 대상 그룹"| NP["사설 워커의 NodePort 30080"]
    NP -->|"Envoy Service"| Proxy["Envoy 프록시"]
    Route["Gateway · HTTPRoute"] -.->|"컨트롤러가 규칙 반영"| Proxy
    Proxy -->|"comments-api Service의 준비된 엔드포인트"| App["댓글 Pod"]
    App -->|"Pod Identity로 쓰기·읽기"| DB[("DynamoDB")]
```

ALB는 공통 입구로 요청을 전달한다. Envoy는 `Host: api.example.test`와 `/comments`가 일치하면 댓글 Pod로 보낸다. ALB가 상태 검사에 사용하는 `/healthz`는 Envoy가 직접 응답한다. 댓글 데이터는 DynamoDB에 남으므로 Pod를 교체해도 같은 ID를 읽을 수 있다. [Gateway API 구성과 검증](docs/gateway-api-lab.md)

- **지표 수집.** ServiceMonitor가 댓글 Service를 수집 대상으로 지정한다. Prometheus가 각 대상의 `/actuator/prometheus`를 읽고 Grafana가 Prometheus에 조회 수와 응답 시간을 질의한다. [ServiceMonitor](deploy/comments/templates/servicemonitor.yaml)
- **시크릿 주입.** ESO가 전용 IAM 역할로 Secrets Manager에서 값을 읽어 Kubernetes Secret을 갱신한다. 댓글 컨테이너는 시작할 때 이 값을 `COMMENTS_DEMO_TOKEN` 환경 변수로 받는다. [ExternalSecret](deploy/comments/templates/externalsecret.yaml) · [댓글 Deployment](deploy/comments/templates/deployment.yaml)

### Jenkins와 Argo CD 배포 파이프라인

```mermaid
flowchart LR
    Source["Git 소스 커밋"] -->|"체크아웃"| CI["Jenkins 빌드 Pod"]
    CI -->|"테스트 통과 후 이미지 게시"| ECR["ECR"]
    CI -->|"게시한 digest 커밋"| Values["Git의 dev.yaml"]
    Values -->|"변경 감지"| CD["Argo CD"]
    CD -->|"Helm 차트와 dev 값 동기화"| Work["EKS Deployment"]
    Work -->|"Pod 교체"| Pod["새 댓글 Pod"]
    ECR -->|"워커가 지정된 digest로 이미지 받기"| Pod
```

| Jenkins의 빌드 결과 | Argo CD의 배포 결과 |
| --- | --- |
| [![SCM 변경으로 시작해 성공한 comments-ci 빌드 12번](screenshot/jenkins-ci-result-screen.png)](screenshot/jenkins-ci-result-screen.png) | [![comments-api가 Synced·Healthy이고 Deployment 아래 ReplicaSet과 Pod가 보이는 화면](screenshot/argocd-comments-api-screen.png)](screenshot/argocd-comments-api-screen.png) |
| 빌드를 시작한 커밋과 실행 결과를 확인할 수 있다. [빌드 이력](screenshot/jenkins-main-screen.png) | Git과 클러스터의 동기화 상태, 해당 Deployment가 만든 Pod를 확인할 수 있다. |

## 설치 및 구현 절차

### 로컬에서 실행하기

Docker Compose, JDK 21, Maven 3.9를 준비한다. 저장소 루트에서 다음 순서로 실행하면 `mvn package`가 DynamoDB Local로 통합 테스트를 수행하고, Docker가 테스트를 통과한 JAR를 이미지에 담는다.

```sh
cd app
docker compose up -d --wait dynamodb
mvn package
docker compose up -d --build api
curl -i -H 'Content-Type: application/json' \
  -d '{"nickname":"demo","content":"첫 댓글"}' http://127.0.0.1:8080/comments
curl -sS http://127.0.0.1:8080/comments
```

`POST /comments`는 닉네임(최대 80자)과 내용(최대 2,000자)을 받아 `201 Created`와 새 ID를 반환한다. 공백 값은 `400`으로 거부한다. `GET /comments`의 목록에서 같은 ID를 확인할 수 있다. 앱만 재시작하면 댓글이 유지되고, `docker compose down`으로 메모리 DB까지 종료하면 데이터가 사라진다.

### 내 PC에서 EKS 관리 API에 접속하기

1. **AWS 입력 준비.** 저장소 루트에서 AWS CLI 로그인을 확인한다. 서울 리전 기본 VPC 안에서 실습 서브넷 CIDR이 기존 서브넷과 겹치지 않는지 확인한다. `infra/cluster/local.auto.tfvars.example`을 `local.auto.tfvars`로 같은 디렉토리에 복사하고 `public_access_cidrs`에 내 PC의 공인 IPv4를 `/32`로 넣는다. [입력 예시](infra/cluster/local.auto.tfvars.example)
2. **AWS 리소스 생성.** `infra/data`와 `infra/registry`를 먼저 적용하고, 이들의 이름을 참조하는 `infra/cluster`를 적용한다. 각 디렉토리에서 `terraform init` → `terraform plan -out=lab.tfplan` → 계획 확인 → `terraform apply lab.tfplan` 순으로 진행한다. EKS와 NAT 등은 생성 시점부터 비용이 발생한다. [EKS 복습 가이드](docs/eks-guidebook.md)
3. **접속 확인.** 아래 명령으로 컨텍스트를 등록한다. 워커가 `Ready`이고 CoreDNS가 `Running`이면 클러스터 위에 앱을 배포할 준비가 된 것이다.

```sh
aws eks update-kubeconfig --name eks-lab-dev --region ap-northeast-2 --alias eks-lab-dev
kubectl --context eks-lab-dev get nodes
kubectl --context eks-lab-dev -n kube-system get pods -l k8s-app=kube-dns
```

### 댓글 앱 배포와 검증

1. **클러스터 구성 요소를 설치한다.** 저장소 루트에서 `bash deploy/<디렉토리>/install.sh eks-lab-dev` 형식으로 Gateway, Jenkins, Argo CD, 모니터링 스택, ESO를 설치한다. Jenkins는 `jenkins` 네임스페이스와 `jenkins-admin-login` Secret을 먼저 준비한다. 최종 dev 값은 HTTPRoute·ServiceMonitor·ExternalSecret을 모두 사용하므로 세 리소스 종류가 등록된 뒤 앱을 동기화한다. [설치 파일](deploy/)
2. **이미지를 게시한다.** Jenkins 작업에 이 저장소의 `Jenkinsfile`, ECR 주소(`ECR_REPOSITORY_URI`), Git 쓰기 자격 증명(`github-app-digest-writer`)을 연결한다. 첫 빌드 후 ECR의 이미지 digest가 `deploy/environments/dev.yaml`에 기록됐는지 확인한다. [Jenkinsfile](Jenkinsfile)
3. **배포한다.** `comments` 네임스페이스를 만들고 Secrets Manager에 `token` 키를 가진 실습용 JSON 값을 등록한 뒤 댓글 SecretStore를 적용한다. Argo CD Application 템플릿의 저장소 URL을 내 저장소에 맞추고 `ECR_REPOSITORY_URL` 자리에 Terraform의 `repository_url` 출력을 넣어 적용한다. 실습에서는 Application의 자동 동기화를 별도로 켰다. [SecretStore](deploy/external-secrets/comments-secretstore.yaml) · [Application 템플릿](deploy/argocd/applications/comments-dev.yaml.tmpl)
4. **결과를 확인하고 종료한다.** 공개 ALB로 댓글을 작성·조회하고, `deploy/monitoring/dashboards`를 `kubectl apply -k`로 반영해 Grafana에서 요청 수를 확인한다. 종료할 때는 Jenkins PVC에 연결된 EBS가 회수됐는지 확인한 뒤 클러스터를 내린다. [라우팅 검증](docs/gateway-api-lab.md) · [종료 순서](docs/teardown-plan.md)

개인 IP가 든 `*.tfvars`, Terraform state·plan, 시크릿 원문은 로컬에 둔다. 클론 후 Python 3와 Gitleaks v8을 준비하고 `git config --local core.hooksPath .githooks`를 한 번 실행하면 커밋·푸시 검사가 활성화된다. [Git 훅 검증 기록](histories/2026-11-29-project-scope.md#11-git-훅-구현과-실제-커밋푸시-검증)

## 기술적 고민과 학습 기록

- **ALB와 Kubernetes 중 어디에서 앱을 고를까?** WAF를 적용할 공개 진입점은 ALB 하나로 유지했다. Envoy Gateway 컨트롤러가 HTTPRoute의 규칙을 프록시에 반영하면 프록시가 요청의 호스트와 경로로 앱을 고른다. 댓글 Pod가 교체돼도 ALB는 계속 워커의 공통 NodePort로 보낼 수 있다. [공유 진입점을 선택한 과정](histories/2026-12-01-gateway-api.md#공통-nodeport를-공개-alb의-대상으로-확정)
- **한 저장소에서 빌드와 배포를 어떻게 구분할까?** Jenkins는 테스트한 이미지의 digest를 Git에 남기고 Argo CD는 그 값을 배포한다. Jenkins가 쓴 dev 값만 바뀌면 앱 빌드를 생략하도록 해, 배포 커밋이 다시 이미지 빌드를 일으키는 순환을 끊었다. [CI와 CD가 만나는 지점](histories/2026-12-02-jenkins.md#jenkins의-ci와-argo-cd의-cd는-어디서-이어질까)
- **시크릿을 교체하면 실행 중인 앱도 새 값을 볼까?** ESO가 Kubernetes Secret을 갱신해도 이미 시작된 프로세스의 환경 변수는 그대로였다. 같은 이미지로 롤아웃해 새 Pod만 새 값을 받는지 비교했다. [기존 Pod와 새 Pod의 비교](histories/2026-12-03-secrets-manager.md#6-5-완료--새-pod에서-교체된-값-확인)
- **Terraform state가 비었는데 왜 디스크가 남았을까?** Jenkins 볼륨을 생성한 주체는 EBS CSI 드라이버였다. 종료 후 AWS에 남은 볼륨을 직접 찾아 삭제했고, 다음 종료 절차에는 클러스터를 내리기 전 EBS ID로 회수를 확인하는 단계를 넣었다. [생성 이력과 해결 방법](histories/2026-12-03-teardown.md)

[날짜별 전체 히스토리](histories/)에서 당시 질문, 검토한 대안, 명령의 출력과 관찰 결과를 함께 읽을 수 있다.
