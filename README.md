# 댓글 API로 배우는 Amazon EKS 배포

Spring 댓글 API 한 개를 로컬 컨테이너에서 시작해 AWS에 배포하는 과정을 공개하는 학습 프로젝트다. 배포가 끝났을 때 확인할 동작은 간단하다. 외부에서 댓글을 작성하고, 앱이 새 버전으로 교체된 뒤에도 같은 주소에서 그 댓글을 읽을 수 있어야 한다.

## 타임라인

- **2026-11-29** — 댓글 작성·조회 API와 모노레포 구조를 정하고, 실습 비용을 고려해 저장소를 RDS에서 DynamoDB로 변경했다. 로컬에서는 Docker로 DynamoDB Local을 실행하고, AWS에서는 Terraform으로 댓글 테이블을 생성할 계획이다. [설계 결정과 작업 기록](histories/2026-11-29-project-scope.md)

## 현재 구현 상태

| 단계 | 상태 | 완료를 확인할 결과 |
| --- | --- | --- |
| 댓글 API와 컨테이너 | 예정 | Docker의 DynamoDB Local을 사용하는 작성·조회 테스트가 통과하고, 앱을 컨테이너로 실행해도 같은 댓글을 읽는다. |
| Terraform과 EKS | 예정 | Terraform으로 AWS 댓글 테이블을 생성하고, ECR에 올린 앱 이미지가 EKS에서 실행된다. |
| DynamoDB와 외부 API | 예정 | 앱 Pod가 IAM 역할로 댓글 테이블에 접근한다. 공개 주소에서 작성한 댓글이 Pod 교체 후에도 조회된다. |
| Jenkins와 Argo CD | 예정 | 테스트를 통과한 커밋의 이미지가 배포되고 실패한 커밋은 게시 단계에서 제외된다. |
| Prometheus와 Grafana | 후속 계획 | 테스트 호출로 늘어난 요청 수와 응답 시간을 대시보드에서 확인한다. |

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

| 경로 | 용도 |
| --- | --- |
| `app/` | Spring 소스, 자동 테스트, 이미지 빌드 파일을 둘 디렉터리 |
| `infra/` | AWS 인프라를 정의할 Terraform 디렉터리 |
| `deploy/` (예정) | Kubernetes 실습부터 추가할 앱 배포 설정. 이후 Argo CD가 이 경로를 추적한다. |
| [histories/](histories/) | 학습자가 입력한 프롬프트, 설계 이유, 작업 과정과 확인 결과를 날짜순으로 기록 |
