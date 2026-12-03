# 6단계 · Secrets Manager 값을 댓글 서버 환경 변수로 받기

학습 요청은 AWS Secrets Manager에 보관한 값을 Spring 댓글 서버가 환경 변수로 읽게 하는 것이다. 실습에는 전용 가짜 토큰을 사용한다. Git에는 시크릿 이름과 필요한 키를 기록하고, 실제 값은 AWS에서 입력한다.

```mermaid
flowchart LR
    AWS["AWS Secrets Manager"] -->|"실습용 token"| ESO["External Secrets Operator"]
    ROLE["ESO 전용 EKS Pod Identity"] -.->|"시크릿 읽기 권한"| ESO
    ESO -->|"주기적으로 동기화"| SECRET["comments 네임스페이스의 Secret"]
    SECRET -->|"컨테이너 시작 시 secretKeyRef로 주입"| APP["댓글 서버 환경 변수 COMMENTS_DEMO_TOKEN"]
```

ESO 컨트롤러가 자신의 ServiceAccount에 연결된 IAM 역할로 AWS에 접근한다. 댓글 앱의 기존 역할은 DynamoDB에 접근할 때 사용한다. kubelet은 댓글 컨테이너가 시작될 때 Kubernetes Secret에서 환경 변수 값을 읽는다. AWS 값 교체, ESO 동기화, 새 Pod 시작을 따로 관찰하면 어느 시점에 앱의 값이 바뀌는지 알 수 있다. [ESO의 EKS Pod Identity 설정](https://external-secrets.io/latest/provider/aws-access/#eks-pod-identity-setup) · [Kubernetes Secret 환경 변수](https://kubernetes.io/docs/tasks/inject-data-application/distribute-credentials-secure/#define-container-environment-variables-using-secret-data)

| 순서 | 실습 | 확인할 결과 |
| --- | --- | --- |
| 6-1 | Terraform으로 `dev/comments/runtime`의 이름과 설명을 정의한다. 적용 후 AWS에서 JSON 키 `token`에 실습값을 등록한다. | 최초 plan은 시크릿 1개 추가이며 기존 DynamoDB 변경은 0건이다. 값 등록 후에는 현재 버전에 `AWSCURRENT`가 표시된다. |
| 6-2 | ESO 컨트롤러의 ServiceAccount에 전용 IAM 역할을 연결한다. 실습용 시크릿 ARN에 읽기 권한을 부여한다. | Pod Identity 연결의 네임스페이스와 ServiceAccount가 ESO 설치 설정과 일치한다. |
| 6-3 | ESO를 설치하고 `comments` 네임스페이스에 `SecretStore`를 만든다. | 컨트롤러 Pod와 `SecretStore`가 준비 상태가 된다. |
| 6-4 | 댓글 Helm 차트에 `ExternalSecret`을 선언하고 Argo CD로 반영한다. | `ExternalSecret`이 `Ready=True`가 되고, `comments-runtime` Secret에 `token` 키가 생긴다. |
| 6-5 | 댓글 Deployment의 `secretKeyRef`로 `COMMENTS_DEMO_TOKEN`을 주입하고 AWS에서 실습값을 교체한다. | ESO 동기화 뒤 기존 컨테이너는 첫 값을 유지한다. Pod를 교체하면 새 컨테이너는 두 번째 값을 받는다. 비교 결과만 확인한다. |

## 6-1 시작 상태

에이전트가 기존 `infra/data`에서 `terraform validate` 통과와 `terraform plan`의 `No changes`를 확인했다. 서울 리전에서 실습 이름 `dev/comments/runtime`을 `DescribeSecret`으로 조회한 결과는 `ResourceNotFoundException`이었다. 다음 검증 대상은 학습자가 작성한 시크릿 생성 계획이다.

학습자가 Terraform에 시크릿을 정의하고 한 개 추가, 변경·삭제 0건인 plan을 확인했다고 보고했다. 에이전트가 로컬 state에서 확인한 관리 대상은 기존 DynamoDB 테이블 한 개였다. 시크릿 적용과 첫 버전 등록은 다음 확인 지점이다. [시크릿 리소스 정의](../infra/data/secrets.tf)

## 6-1 완료 · AWS의 현재 버전 확인

적용 후 에이전트가 `terraform state list`에서 `aws_secretsmanager_secret.comments_runtime`을 확인했다. AWS `DescribeSecret`의 버전 메타데이터에서도 `AWSCURRENT`가 확인됐다. 이 두 결과로 시크릿이 Terraform의 관리 대상이며 AWS에 현재 값 버전이 존재한다는 점을 검증했다.

## 6-2 · ESO 읽기 권한의 적용 범위 확인

학습자가 ESO 전용 IAM 역할, 실습용 시크릿 한 개의 `GetSecretValue` 정책, `external-secrets` 네임스페이스의 동명 ServiceAccount에 대한 Pod Identity 연결을 작성했다. 에이전트가 실행한 `infra/cluster`의 plan은 이 세 리소스의 추가와 변경·삭제 0건을 표시했다. 다음 확인 지점은 적용 후 EKS에 등록된 연결이다. [IAM 구성](../infra/cluster/iam.tf)

에이전트가 적용 후 Terraform state에서 세 리소스를 확인하고 EKS에서 `external-secrets/external-secrets` 연결을 조회해 6-2를 완료했다. 6-3 설치 전 공식 Helm 차트 2.15.0을 로컬 렌더링한 결과, 주 컨트롤러가 이 ServiceAccount를 사용하고 웹훅과 인증서 컨트롤러는 각자의 ServiceAccount를 사용한다. 차트에는 `SecretStore`와 `ExternalSecret`의 `external-secrets.io/v1` 정의가 포함된다. [공식 차트 릴리스](https://github.com/external-secrets/external-secrets/releases/tag/helm-chart-2.15.0)

## 6-3 · Helm 설치 중 EKS 주소 조회 실패

학습자가 설치를 시도할 때 EKS API 호스트 이름을 조회하는 단계에서 `no such host`와 `i/o timeout`이 연이어 발생했다. 이후 에이전트가 같은 PC에서 확인했을 때 클러스터는 `ACTIVE`였고, kubeconfig의 주소가 AWS의 현재 주소와 일치했다. 시스템 DNS 조회는 성공했고 EKS의 `/readyz`도 `ok`를 반환했다. 당시 DNS 오류의 정확한 원인은 확인되지 않았다. 조회 시점에는 ESO Helm 릴리스가 없었다.

설치 후 학습자가 공유한 출력에서 주 컨트롤러, 인증서 컨트롤러, 웹훅 Pod가 모두 준비됐고 주 컨트롤러가 `external-secrets` ServiceAccount로 실행되는 것을 확인했다. 에이전트가 EKS에서 조회한 `SecretStore` CRD의 제공 버전은 `v1`이었다. 이 시점에 `comments` 네임스페이스의 `SecretStore` 목록은 비어 있었다.

## ESO 설치용 values 파일은 왜 두었을까?

Helm은 설치할 때 차트 기본값에 `-f`로 전달한 설정을 덧씌운다. 에이전트가 차트 2.15.0의 기본값을 확인한 결과 `installCRDs`와 `serviceAccount.create`는 이미 `true`였다. `serviceAccount.name`의 기본값은 빈 문자열이지만, 현재 릴리스 이름으로 로컬 렌더링하면 컨트롤러의 ServiceAccount 이름은 `external-secrets`가 된다. 이 이름을 파일에 명시하면 Helm 릴리스 이름을 바꿔도 Terraform의 Pod Identity 연결과 같은 이름을 사용한다. 앱이 받을 값의 원본은 AWS Secrets Manager에 있고, 이 파일은 ESO의 설치 구성을 기록한다. [Helm values의 적용 순서](https://helm.sh/docs/chart_template_guide/values_files/)

## 6-3 완료 · 댓글 SecretStore 검증

에이전트가 EKS의 `comments` 네임스페이스에서 `aws-secrets-manager`의 상태가 `Ready=True`, 사유가 `Valid`인 것을 확인했다. 같은 네임스페이스의 `ExternalSecret` 목록은 비어 있었다. AWS에 저장된 `token`을 Kubernetes Secret으로 동기화하는 것은 6-4에서 검증한다. [SecretStore 설정](../deploy/external-secrets/comments-secretstore.yaml)

## 댓글 차트를 푸시하면 누가 Secret을 만들까?

에이전트가 EKS의 `comments-api` Application에서 `main`의 `deploy/comments` 차트, dev values 및 자동 동기화 활성화를 확인했다. 로컬 dev 렌더링 결과에는 `comments-runtime` ExternalSecret이 포함됐다. 커밋이 `main`에 반영되면 Argo CD가 이 규칙을 적용하고, ESO가 규칙에 따라 AWS에서 값을 읽어 같은 이름의 Kubernetes Secret을 만든다. [댓글 차트 템플릿](../deploy/comments/templates/externalsecret.yaml) · [Argo CD 자동 동기화](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/)

## 6-4 완료 · Git 푸시 후 시크릿 동기화

커밋 `129b5e1` 푸시 후 에이전트가 EKS에서 같은 커밋의 Argo CD 상태 `Synced / Healthy`와 ExternalSecret의 `Ready=True`, `SecretSynced`를 확인했다. 생성된 Kubernetes Secret의 소유자는 `ExternalSecret/comments-runtime`이었고 데이터 키는 `token`이었다. 다음 단계에서는 Deployment의 `secretKeyRef`로 이 키를 댓글 컨테이너에 전달한다.

## 6-5 · 댓글 컨테이너에 첫 환경 변수 주입

Argo CD가 커밋 `6b27c1f`를 동기화하고 댓글 Deployment의 롤아웃이 완료됐다. 에이전트는 변경 전 컨테이너에서 `env missing`을, 새 컨테이너에서 `test -n "$COMMENTS_DEMO_TOKEN"`의 성공과 `env present`를 확인했다. 실제 값은 출력하지 않았다. 다음 실습은 AWS의 값을 교체하고 기존 Pod와 교체 후 Pod가 각각 어느 값을 사용하는지 확인하는 것이다. [댓글 Deployment](../deploy/comments/templates/deployment.yaml)

값 교체 후 에이전트가 같은 시점에 두 곳의 버전 표시를 비교했다. ESO는 `SecretSynced`였고 Kubernetes Secret은 `v2`였지만, 이미 실행 중인 댓글 컨테이너의 환경 변수는 `previous`였다. 로컬 dev 차트에서는 Pod 템플릿의 `comments-api/secret-revision`이 문자열 `"2"`로 렌더링됐다. 이 변경을 배포한 뒤 새 Pod가 `v2`를 받는지가 마지막 확인 지점이다.

## 6-5 완료 · 새 Pod에서 교체된 값 확인

Argo CD가 커밋 `ded1e04`를 동기화한 뒤 댓글 Deployment의 롤아웃이 완료됐다. 에이전트가 배포 표시 `2`인 새 Pod의 준비 상태와 `COMMENTS_DEMO_TOKEN`의 버전 표시 `v2`를 확인했다. 이로써 ESO 동기화 후에도 기존 컨테이너는 시작 시 받은 환경 변수를 유지하고, 새 컨테이너는 갱신된 Secret에서 값을 받는 동작을 검증했다. 확인 명령은 토큰 원문을 출력하지 않았다.
