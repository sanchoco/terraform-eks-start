# Terraform을 곁들인 Amazon EKS 운영 실습

Docker에 익숙하고, 현업에서 Argo CD로 Kubernetes 환경에 애플리케이션을 배포하고 운영한 경험이 있다. 이번 실습의 목표는 **그 배포 환경을 처음부터 직접 구축하고, 코드 변경이 실제 서비스에 반영되기까지의 과정을 내 손으로 재현하는 것**이다.

익숙한 Spring 댓글 API 구현과 로컬 테스트, 컨테이너화는 AI에 맡긴다. 나는 Terraform으로 EKS를 구성하고, Jenkins가 테스트한 커밋의 이미지를 ECR에 게시한 뒤 Argo CD가 해당 버전을 배포하도록 CI/CD를 연결한다. 소스 커밋부터 실행 중인 Pod까지 직접 추적하면서, 배포가 멈췄을 때 어느 단계부터 확인할지 설명할 수 있는 수준까지 이해를 다지고자 한다.

## 타임라인

- **2026-11-29** — 댓글 API와 모노레포 구조를 정하고, 로컬은 Docker의 DynamoDB Local, AWS는 Terraform으로 생성할 DynamoDB 테이블을 쓰기로 했다. 공개 저장소에 금지 파일과 시크릿을 검사하는 Git 훅을 구현하고, 임시 원격 저장소에서 실제 커밋·푸시 차단을 검증했다. [설계 결정과 작업 기록](histories/2026-11-29-project-scope.md)

## 구현 단계

| 단계 | 구현자 | 상태 | 완료를 확인할 결과 |
| --- | --- | --- | --- |
| 댓글 API와 컨테이너 | AI | 예정 | Docker의 DynamoDB Local을 사용하는 작성·조회 테스트가 통과하고, 앱을 컨테이너로 실행해도 같은 댓글을 읽는다. |
| Terraform과 EKS | 본인 | 예정 | Terraform으로 AWS 댓글 테이블을 생성하고, ECR에 올린 앱 이미지가 EKS에서 실행된다. |
| DynamoDB와 외부 API | 본인 | 예정 | 앱 Pod가 IAM 역할로 댓글 테이블에 접근한다. 공개 주소에서 작성한 댓글이 Pod 교체 후에도 조회된다. |
| Jenkins와 Argo CD | 본인 | 예정 | 테스트를 통과한 커밋의 이미지가 배포되고 실패한 커밋은 게시 단계에서 제외된다. |
| Prometheus와 Grafana | 본인 | 후속 계획 | 테스트 호출로 늘어난 요청 수와 응답 시간을 대시보드에서 확인한다. |

## 댓글 API 설계

| 요청 | 입력 | 예정된 응답 |
| --- | --- | --- |
| `POST /comments` | JSON 본문에 닉네임(`nickname`)과 내용(`content`) | 댓글 한 건을 저장하고 `201 Created` |
| `GET /comments` | 없음 | `200 OK`와 댓글 목록. 비어 있으면 `[]` |

## 목표 아키텍처

**로컬 실습**에서는 Docker에 DynamoDB Local을 띄우고 댓글 테이블을 준비한다. Spring 앱의 AWS SDK에는 로컬 엔드포인트와 테스트용 자격 증명을 지정한다. 앱을 호스트에서 실행할 때는 호스트에 공개한 포트로, 앱도 컨테이너로 실행할 때는 같은 Docker 네트워크의 DB 서비스 이름으로 접속한다. 첫 확인은 댓글 한 건을 POST하고 앱만 재시작한 뒤 GET에서 같은 닉네임과 내용을 찾는 것이다. 이 시나리오를 Jenkins에서도 실행할 통합 테스트로 사용한다. [AWS의 DynamoDB Local 안내](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/DynamoDBLocal.DownloadingAndRunning.html)

**AWS 배포**에서는 Terraform으로 관리형 DynamoDB 테이블을 생성한다. 로컬과 AWS 테이블은 같은 기본 키 구조를 사용하며 각각 독립된 데이터를 보관한다.

```mermaid
flowchart LR
    Client["외부 클라이언트"] -->|HTTPS| ALB["공개 ALB"]
    ALB -->|댓글 작성·조회| Pod["EKS의 Spring 앱"]
    Pod -->|AWS SDK로 댓글 저장·조회| DB[("DynamoDB 댓글 테이블")]
    ID["EKS Pod Identity"] -->|앱 IAM 역할의 임시 자격 증명| Pod
    Source["앱 소스 변경"] -->|테스트·빌드| CI["Jenkins"]
    CI -->|이미지 게시| ECR["ECR"]
    CI -->|이미지 버전 갱신| Git["Git 배포 설정"]
    Git -->|변경 감지| CD["Argo CD"]
    CD -->|원하는 버전 배포| Pod
    ECR -->|이미지 제공| Pod
```

Terraform은 네트워크, EKS, ECR, DynamoDB와 IAM을 구성한다. 앱 전용 ServiceAccount에 IAM 역할을 연결하면 Java의 AWS SDK가 Pod Identity를 통해 임시 자격 증명을 받아 요청에 서명한다. 역할에는 댓글 테이블에서 앱이 사용하는 읽기·쓰기 작업만 허용한다. AWS 권한은 EKS에서 실제 댓글 작성·조회로 검증한다. [EKS Pod Identity의 동작 방식](https://docs.aws.amazon.com/eks/latest/userguide/pod-id-how-it-works.html)

간헐적인 실습 트래픽을 가정해 DynamoDB의 읽기·쓰기 용량은 요청량에 따라 과금되는 온디맨드 방식을 후보로 둔다. 예산에는 테이블 저장 공간과 EKS 등 주변 인프라 비용도 포함한다. [DynamoDB 온디맨드 용량](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/on-demand-capacity-mode.html)

## 저장소 구성

배포 실습에서는 이 저장소의 `deploy/`를 Argo CD의 소스로 사용할 예정이다. Jenkins가 테스트를 통과한 이미지에 소스 커밋 SHA를 태그로 붙여 각자 사용하는 ECR에 게시한다. 첫 배포에서는 학습자가 게시 결과의 digest를 `deploy/`에 기록한다. ECR 저장소 URI는 클러스터를 구성할 때 환경별로 한 번 지정하고, 배포 시 URI와 Git의 digest를 합쳐 `<ECR 저장소 URI>@sha256:<digest>`를 만든다. 예를 들어 Helm을 쓰면 저장소 URI를 Argo CD Application의 파라미터로 전달할 수 있다. [Argo CD의 Helm 파라미터](https://argo-cd.readthedocs.io/en/stable/user-guide/helm/#helm-parameters)

수동 변경으로 배포를 확인한 뒤에는 Jenkins가 그 한 줄을 갱신하도록 자동화할 계획이다. `deploy/`만 바뀐 커밋에서는 Jenkins의 앱 빌드 단계를 건너뛰고, Argo CD가 변경된 배포 설정을 EKS에 동기화한다.

| 경로 | 용도 |
| --- | --- |
| `app/` | Spring 소스, 자동 테스트, 이미지 빌드 파일을 둘 디렉터리 |
| `infra/` | AWS 인프라를 정의할 Terraform 디렉터리 |
| `deploy/` (예정) | Kubernetes 실습부터 추가할 앱 배포 설정. 이후 Argo CD가 이 경로를 추적한다. |
| [histories/](histories/) | 학습자가 입력한 프롬프트, 설계 이유, 작업 과정과 확인 결과를 날짜순으로 기록 |

## 내 AWS 환경에서 재사용하기

설계 목표는 각자가 자신의 계정에서 **소스 수정 없이 설정만으로** 같은 실습을 진행하는 것이다. 앱은 테이블 이름과 로컬 DynamoDB 주소를 실행 설정으로 받고, EKS에서는 Pod Identity로 인증한다. Terraform은 리전과 리소스 이름을 입력으로 받고, 직접 생성한 VPC·서브넷·IAM 역할의 ID와 ARN은 리소스 참조로 연결한다. Jenkins와 Argo CD에는 각자 사용하는 Git 저장소와 ECR 정보를 설정한다.

로컬 설정은 `.env`, Terraform의 개인 입력은 `*.tfvars`, 임의 이름의 비공개 파일은 `.local/` 아래에 둔다. 공유용 설정 예시는 `.env.example`, `terraform.tfvars.example`처럼 구분하고 가상 값으로 작성한다. Terraform 상태·저장한 plan과 DynamoDB Local의 댓글 데이터도 Git 제외 대상이다. 공개할 문서·로그 발췌·스크린샷에는 테스트 데이터를 사용하고, 커밋 전에는 `git diff --cached`로 실제 공개될 변경을 확인한다. Git 제외 규칙은 이미 추적 중인 파일에도 들어갈 수 있는 민감한 값까지 검사해 주지는 않는다. [저장소 제외 규칙](.gitignore) · [Git 공식 문서](https://git-scm.com/docs/gitignore)

### 커밋·푸시 전 검사

새로 클론한 환경에는 Git, Python 3, Gitleaks v8이 필요하다. macOS에서는 `brew install gitleaks`로 설치할 수 있다. 저장소 루트에서 `git config --local core.hooksPath .githooks`를 한 번 실행해 훅을 활성화한다. 검증에 사용한 Gitleaks 버전은 8.30.1이다. [Gitleaks 설치 안내](https://github.com/gitleaks/gitleaks#installing)

- **커밋 전**에는 Git 인덱스에 포함된 경로를 루트 `.gitignore`와 대조하고, 스테이징된 변경 내용을 Gitleaks로 검사한다. 강제로 추가한 금지 파일과 공개 문서에 붙여 넣은 토큰도 검사 대상이다.
- **푸시 전**에는 갱신할 원격 ref마다 새로 전달될 커밋의 파일 경로와 변경 내용을 검사한다. 새 브랜치나 태그는 대상 커밋의 조상까지 검사한다. 검사 도구를 실행할 수 없거나 이력이 불완전하면 푸시를 중단한다.
- **재검증**은 `python3 tests/guardrails.py`로 실행한다. 임시 Git 저장소와 로컬 bare 원격에서 가짜 토큰과 빈 상태 파일의 차단 여부, 안전한 변경의 통과 여부를 확인한다. 로컬 훅의 보호 범위는 훅을 활성화한 클론이다.
