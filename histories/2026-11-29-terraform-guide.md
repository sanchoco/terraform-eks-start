# 2026-11-29 · 댓글 앱을 위한 Terraform과 EKS 설계

## 학습자 프롬프트

> 이제 테라폼 작성하려고 해.
>
> 1. 다이나모db 인프라 생성
> 2. eks 인프라 생성
>
> 크게는 두개로 나눌 수 있을 것이고 자잘하게 시크릿매니저,iam, role 등이 있을 것 같아.
>
> 작업에 대한 가이드라인을 알려주고, 구현시 유의사항 및 eks 구성시 알아야되는 주요 개념을 알려줘
>
> 테라폼에 대한 부분도 가이드라인을 알려줘야 해

## 첫 설계

댓글 데이터는 보존하면서 EKS를 지우고 다시 만드는 실습을 가정한다. Terraform을 실행하는 디렉터리를 `infra/data/`와 `infra/cluster/` 두 개로 나누는 것을 권한다. 각각 별도 state를 갖고, 클러스터 쪽은 입력받은 테이블 이름으로 기존 테이블을 조회해 ARN을 앱 IAM 정책에 연결한다. 최초 적용 순서는 data, cluster다.

```mermaid
flowchart LR
    Dev["학습자 · Terraform"] -->|생성| D["DynamoDB 댓글 테이블"]
    Dev -->|생성| C["EKS 제어 영역과 노드 그룹"]
    User["학습자 · kubectl"] -->|Access Entry와 접근 권한| C
    Node["EC2 노드"] -->|노드 역할로 이미지 가져오기| ECR["ECR"]
    Pod["댓글 앱 Pod"] -->|ServiceAccount에 연결된 IAM 역할로 PutItem · Scan| D
```

## Terraform 작성 순서

1. **실행 위치와 신원** · 각 디렉터리가 독립적으로 초기화·계획·적용하는 루트 모듈이다. 같은 디렉터리의 모든 `.tf` 파일은 한 구성으로 읽힌다. `versions.tf`에는 CLI와 AWS provider 버전 제약을, `variables.tf`에는 리전·이름 등 입력을, `outputs.tf`에는 다음 단계에서 필요한 결과만 둔다. AWS CLI 프로필 또는 SSO를 사용하고 `aws sts get-caller-identity`로 대상 계정을 로컬에서 확인한다.
2. **state 보관** · 첫 개인 실습은 로컬 state로 시작할 수 있다. state는 코드의 리소스 주소와 실제 AWS 객체의 대응표이므로 삭제하면 다음 실행이 기존 객체를 자동으로 이어받지 못한다. S3 backend로 옮길 때는 버킷을 먼저 마련하고, 버전 관리·접근 제한과 S3 잠금(`use_lockfile`)을 설정한다. 두 루트의 state key는 구분하고 기존 state는 `init -migrate-state`로 이전한다. 각 루트의 `.terraform.lock.hcl`은 커밋하고 state·실제 tfvars·저장한 plan은 Git에서 제외한다. [Terraform S3 backend](https://developer.hashicorp.com/terraform/language/backend/s3)
3. **댓글 테이블** · `aws_dynamodb_table`에 테이블명, 문자열 파티션 키 `id`, 온디맨드 용량부터 정의한다. `nickname`과 `content`는 앱이 항목을 쓸 때 저장한다. 인덱스에 쓰지 않는 두 필드를 Terraform 키 속성에 추가할 필요가 없다. 앱은 AWS에서 `local` 프로필을 끄고 `COMMENTS_TABLE`과 리전을 받으며 테이블 생성은 Terraform이 맡는다. [앱의 데이터 접근 코드](../app/src/main/java/dev/eks/comments/CommentsController.java)
4. **검토와 적용** · data 디렉터리에서 `terraform fmt`, `terraform init`, `terraform validate`, `terraform plan -out=review.tfplan` 순으로 진행한다. 첫 계획의 변경은 테이블 하나의 생성이다. 이름·키·리전을 대조하고 적용할 때는 `terraform apply review.tfplan`으로 검토한 계획을 사용한다. AWS에서 테이블이 ACTIVE인지, 다시 plan했을 때 변경이 없는지 확인한다.

## EKS를 구성하며 확인할 경계

| 순서 | 직접 결정하거나 구성할 것 | 완료 기준 |
| --- | --- | --- |
| 네트워크 | 2개 가용 영역에 걸쳐 서브넷을 설계한다. 공개 ALB용 서브넷에는 인터넷 게이트웨이 경로를, 사설 노드에는 ECR·S3·DynamoDB·EKS Auth 등에 접근할 경로를 둔다. NAT와 VPC 엔드포인트의 비용 및 도달 범위를 비교한다. | 외부 요청의 유입, 노드의 이미지 다운로드, Pod의 DB 호출 경로를 각각 그릴 수 있다. |
| 제어 영역과 관리자 | 표준 EKS와 EC2 관리형 노드 그룹을 가정한다. 지원 기간을 확인해 Kubernetes 버전을 정하고, API endpoint의 private 접근과 로컬 관리 경로를 설계한다. public 접근을 사용하면 내 접속 CIDR로 제한한다. 관리자 IAM 신원에는 EKS Access Entry와 접근 정책 또는 RBAC 바인딩을 구성한다. | kubeconfig를 갱신하고 `kubectl auth can-i get nodes`가 의도한 결과를 반환한다. |
| 노드와 애드온 | 클러스터 역할과 EC2 노드 역할을 구분한다. VPC CNI는 Pod 네트워크, CoreDNS는 이름 해석, kube-proxy는 Service 트래픽 처리를 맡는다. Pod Identity Agent는 앱에 임시 AWS 자격 증명을 전달한다. | `kubectl get nodes`가 Ready이고 `kubectl -n kube-system get pods`에서 선택한 애드온이 정상이다. CNI가 사용할 서브넷 IP 여유도 확인한다. |
| 이미지와 앱 권한 | 노드 아키텍처와 ECR 이미지의 플랫폼을 맞춘다. 앱 전용 ServiceAccount를 만들고 정확한 클러스터·namespace·ServiceAccount에 앱 역할을 연결한다. 신뢰 정책은 Pod Identity 서비스가 역할을 맡도록, 권한 정책은 해당 테이블 ARN에 PutItem과 Scan을 허용하도록 작성한다. | 먼저 port-forward로 POST와 GET이 된다. Pod 교체 후에도 같은 ID가 보인다. |
| 공개와 배포 | 내부 호출 후에 AWS Load Balancer Controller와 Ingress를 붙인다. Terraform과 Argo CD가 같은 Deployment를 동시에 관리하지 않도록 AWS 기반은 Terraform, 앱 배포 선언은 Git과 Argo CD가 소유한다. | 포트 포워딩을 끄고도 외부에서 댓글을 작성·조회할 수 있다. |

Secrets Manager는 나중에 외부 서비스 토큰처럼 실제 비밀값이 생기면 도입한다. 현재 앱은 SDK 기본 자격 증명 경로와 Pod Identity로 DynamoDB를 호출한다. 실습 종료 시에는 Argo CD의 재생성을 멈추고 Ingress를 정리한 뒤 ALB 삭제를 확인한다. 클러스터 쪽 destroy 계획에서 노드, 네트워크, ECR 이미지의 보존 여부를 확인하고 data 쪽 테이블은 별도로 정리한다. [EKS 네트워킹](https://docs.aws.amazon.com/eks/latest/userguide/network-reqs.html) · [사설 노드의 AWS 서비스 접근](https://docs.aws.amazon.com/eks/latest/userguide/private-clusters.html) · [EKS 접근 관리](https://docs.aws.amazon.com/eks/latest/userguide/access-entries.html) · [Pod Identity 연결](https://docs.aws.amazon.com/eks/latest/userguide/pod-id-association.html) · [ALB Ingress](https://docs.aws.amazon.com/eks/latest/userguide/alb-ingress.html) · [EKS 비용](https://aws.amazon.com/eks/pricing/)

이번 작업은 앱 코드를 기준으로 테이블 사양과 필요한 AWS 권한을 확인하고 구축 순서와 완료 기준을 정리한 설계 검토다. 다음 실습은 data 루트에서 테이블 한 개의 plan을 읽는 것이다.

## 후속 실습 · DynamoDB 한 개의 plan 읽기

> 그럼 다이나모DB부터 내가 직접 작성해볼게. infra/data에 어떤 파일을 만들고 각각 뭘 정의해야 하는지, 테이블 하나가 생성된다는 plan을 확인하는 데까지 단계별로 가이드해줘.

**출발점** · 상위 infra에는 AWS provider 초기화 기록이 있고 data 디렉터리는 비어 있었다. data를 독립 루트로 초기화하도록 안내했다. 학습자가 직접 작성할 구성은 provider와 버전 제약, 리전·테이블 이름 변수, 문자열 id를 파티션 키로 쓰는 댓글 테이블이다. 테이블 이름과 ARN 출력은 선택 사항이다.

**예상 완료 기준** · data에서 검증을 통과하고 plan에 aws_dynamodb_table.comments 생성 한 건만 나타나야 한다. 이번 요청의 범위는 plan을 읽는 단계까지다.

## 첫 plan의 AWS 인증 오류

> terraform plan -out=comments.tfplan
>
> Error: No valid credential sources found

**진단** · AWS CLI의 콘솔 로그인 세션으로 STS 호출이 성공했다. AWS provider 5.100.0에서 같은 세션의 임시 자격 증명을 CLI의 credential_process로 전달해 파일 저장 없이 plan을 다시 실행했다. 테이블 생성 한 건, 변경·삭제 0건을 확인했다.

**코드 리뷰** · plan의 실제 테이블 이름은 문자열 리터럴 `var.table_name`이었다. 변수 선언 파일은 비어 있어, 학습자가 문자열 입력 변수를 선언하고 리소스 이름에서 따옴표 없이 참조한 뒤 다시 plan하도록 안내했다. AWS 리소스 생성은 수행하지 않았다.

## 입력 변수의 범위

> variable.tf는 어떻게 구성하면 좋을지

현재 테이블 이름과 배포 리전을 문자열 입력으로 선언하고, 리소스와 provider에서 각각 참조하도록 안내했다. 앱이 요구하는 문자열 파티션 키 id는 테이블 정의에 둔다. 학습자가 직접 작성한 뒤 테이블 이름만 바꿔 plan에 반영되는지 확인하는 실습이다.

**학습자가 공유한 plan 결과 (발췌)**

```text
# aws_dynamodb_table.comments will be created
+ billing_mode = "PAY_PER_REQUEST"
+ hash_key     = "id"
+ name         = "comments-dev"
Plan: 1 to add, 0 to change, 0 to destroy.
```

테이블 이름 기본값은 `comments`이고, 이번 계획에는 `comments-dev`가 반영됐다. 공유된 출력에서 문자열 파티션 키 `id`와 생성 예상 한 건을 확인했다. 이번 검증 범위는 plan까지다.

## 저장한 계획의 적용과 AWS 검증

> 기본값으로도 comments 테이블 한 개 생성되는 plan 확인했어. 이제 이 plan을 적용하고 AWS에 테이블이 제대로 생성됐는지 확인하는 과정 알려줘.

학습자가 기본값 `comments`에서도 단일 테이블 생성 계획을 확인했다. 다음 실습은 같은 프로필에서 저장한 계획을 검토하고 적용한 뒤, 서울 리전의 DynamoDB에서 테이블 상태·키·과금 방식을 조회하는 것이다. Terraform state에 리소스 주소가 기록되고 후속 plan의 변경이 0개인지까지 대조한다. 현재 확인된 진척은 기본값 plan까지다.

## EKS 네트워크 첫 실습

> comments 테이블이 ACTIVE이고 terraform plan에서 No changes까지 확인했어. 이제 EKS 구성을 위해 infra/cluster에 VPC랑 서브넷부터 직접 작성하려고 해. 어떤 파일을 만들고 뭘 정의해야 하는지 단계별로 알려줘.

**학습자가 확인한 결과** · AWS의 댓글 테이블이 ACTIVE이고 data 루트의 후속 plan에 변경이 없었다.

**다음 설계** · 독립된 cluster 루트에 provider 설정, 입력 변수, VPC와 서브넷 정의를 작성한다. 두 가용 영역에 각각 ALB용과 노드용 서브넷을 배치하고 첫 plan에서는 VPC 1개와 서브넷 4개를 확인한다. 이후 공개 서브넷과 인터넷 게이트웨이를 라우팅 테이블로 연결하고, 사설 노드의 아웃바운드 경로를 선택한다. 이 단계에서 네트워크 리소스를 생성했다는 기록은 없다.

