# ECR 코드로 읽는 Terraform 블록

> data output resource variable이 있고 그 외의 것들이 하는 역할과 이유는?

댓글 이미지를 담는 ECR 저장소를 예로 들면, 입력은 저장소 이름이고 Terraform이 관리할 대상은 ECR 저장소다. 적용 후 알고 싶은 값은 이미지를 push할 저장소 주소다. 각각 `variable`, `resource`, `output`에 해당한다. [변수](../infra/registry/variable.tf) · [ECR과 출력](../infra/registry/ecr.tf)

```mermaid
flowchart LR
    T["terraform · 필요한 AWS 플러그인과 버전"] -->|"플러그인 설치 (init)"| P["provider · AWS 리전과 접속 설정"]
    R["variable · aws_region"] -->|"어느 리전인가"| P
    N["variable · repository_name"] -->|"저장소 이름"| E["resource · ECR 저장소"]
    P -->|"AWS API 호출"| E
    E -->|"repository_url 속성"| O["output · 저장소 주소"]
```

| 블록 | 담당하는 일 | 이 실습에 대입하면 |
| --- | --- | --- |
| `terraform` | Terraform CLI 버전, 필요한 provider의 출처·버전 등 실행 요건을 선언한다. | `required_version`은 CLI 버전, `required_providers`의 `hashicorp/aws`는 AWS 플러그인이다. [실제 설정](../infra/registry/terraform.tf) |
| `provider` | 설치한 플러그인이 어떤 환경에 연결할지 설정한다. | `provider "aws"`에서 `region = var.aws_region`을 읽는다. 인증은 실행 환경의 AWS 프로필 등에서 가져온다. |
| `variable` | 모듈을 실행할 때 받을 입력을 선언한다. 기본값·타입·입력 검사를 둘 수 있다. | `repository_name`의 기본값은 `comments-api`이고 호출할 때 재정의할 수 있다. |
| `locals` | 모듈 안에서 쓸 값이나 계산식에 이름을 붙인다. 참조할 때는 단수형 `local.이름`을 쓴다. | 환경 이름과 프로젝트 이름으로 공통 태그를 조합하는 식을 여러 곳에서 사용할 때 적합하다. [지역 값](https://developer.hashicorp.com/terraform/language/values/locals) |
| `data` | provider를 통해 필요한 데이터를 읽는다. 기존 인프라의 속성을 찾아 다른 블록에 전달할 수 있다. | `data.aws_vpc.default.id`로 기본 VPC의 ID를 읽어 서브넷 생성에 사용한다. [VPC 조회](../infra/cluster/vpc.tf) · [서브넷 정의](../infra/cluster/subnets.tf) |
| `resource` | 인프라가 어떤 상태여야 하는지 선언한다. Terraform은 state와 실제 대상을 대조해 생성·변경·삭제를 계획한다. | `aws_ecr_repository.comments`가 저장소 이름과 태그 변경 정책을 관리한다. |
| `output` | 모듈에서 꺼내 쓸 결과에 이름을 붙인다. | 루트 모듈의 결과는 `terraform output`으로 조회한다. 자식 모듈의 결과는 부모에서 `module.호출이름.출력이름`으로 참조한다. [출력 값](https://developer.hashicorp.com/terraform/language/values/outputs) |
| `module` | 다른 디렉터리나 레지스트리의 Terraform 코드 묶음을 입력과 함께 호출한다. | 같은 네트워크 구성을 dev와 staging에 반복할 때 유용하다. 현재 `infra/data`, `infra/cluster`, `infra/registry`는 각각 따로 실행하는 루트 모듈이다. |

`for_each`와 `depends_on`은 블록 내부에서 Terraform의 동작을 조절하는 메타 인자다. `for_each`는 정책 이름 3개로 IAM 정책 연결 3개를 만들고, `depends_on`은 정책 연결이 끝날 때까지 노드 그룹 생성을 기다리게 한다. `scaling_config`는 노드 그룹 리소스가 제공하는 하위 블록으로 목표 노드 수와 범위를 정한다. [IAM 정의](../infra/cluster/iam.tf) · [노드 그룹](../infra/cluster/nodes.tf) · [메타 인자](https://developer.hashicorp.com/terraform/language/meta-arguments)

**복습 문제.** `output "repository_url"`만 제거하고 적용하면 ECR 저장소도 사라질까? 저장소는 `resource`가 계속 관리한다. 루트 모듈이 그 주소를 출력값으로 제공하는 동작만 사라진다. 같은 디렉터리 안에서 이 블록을 `ecr.tf`에서 `outputs.tf`로 옮기는 것만으로는 동작이 달라지지 않는다.

## 루트 모듈에서 자식 모듈을 어떻게 호출할까?

> 아직 모듈은 안사용한 것 같은데 어떻게 사용할 수 있는거야?

현재 `infra/registry`는 그 디렉터리에서 Terraform을 실행할 때의 루트 모듈이다. 지금은 ECR 리소스를 직접 선언한다. 같은 태그 정책으로 여러 저장소를 만들고 싶다면 “저장소 이름을 받아 ECR 하나를 관리하고 URL을 반환하는 구성”을 자식 모듈로 분리할 수 있다. 아래는 개념 예시다.

```text
infra/registry (루트)  ── repository_name 전달 ──→  infra/modules/ecr (자식)
                      ←── repository_url 반환 ──  variable → resource → output
```

자식 디렉터리에는 입력 `variable "repository_name"`, 저장소 `resource "aws_ecr_repository" "this"`, 결과 `output "repository_url"`을 둔다. 저장소 이름은 `var.repository_name`에서 가져오고 출력값은 `aws_ecr_repository.this.repository_url`이다. 자식은 `required_providers`에 자신이 쓰는 `hashicorp/aws`를 선언하고, 리전과 인증에 쓸 기본 AWS provider 설정은 루트에서 상속받는다. [모듈의 provider 설정](https://developer.hashicorp.com/terraform/language/modules/develop/providers)

```hcl
# infra/registry에서 기존 ECR 리소스 선언을 대신할 호출 예시
module "comments" {
  source          = "../modules/ecr"
  repository_name = var.repository_name
}

output "repository_url" {
  value = module.comments.repository_url
}
```

`source`는 호출하는 모듈에서 본 상대 경로다. 새 호출을 추가한 뒤 루트에서 `terraform -chdir=infra/registry init`과 `terraform -chdir=infra/registry plan`을 실행하면 `module.comments.aws_ecr_repository.this`라는 주소를 확인할 수 있다. 자식의 리소스도 이 루트의 state에서 관리한다. 이미 적용한 리소스를 옮길 때는 루트의 `moved` 블록에서 `from = aws_ecr_repository.comments`와 `to = module.comments.aws_ecr_repository.this`를 연결하고, plan에 의도하지 않은 삭제와 재생성이 없는지 확인한다. [모듈 호출](https://developer.hashicorp.com/terraform/language/modules/syntax) · [리소스를 자식 모듈로 이동](https://developer.hashicorp.com/terraform/language/modules/develop/refactoring)

## 댓글 이미지 저장소 생성 확인

학습자가 Terraform 적용을 완료한 뒤 `infra/registry`의 state에서 `aws_ecr_repository.comments`를 확인했다. AWS ECR을 조회한 결과 서울 리전에 `comments-api` 저장소가 있고 태그 정책은 `IMMUTABLE`이었다. 이 시점의 이미지는 0개였다. 다음 실습은 로컬에서 테스트를 통과한 JAR를 워커 아키텍처에 맞는 이미지로 빌드한 뒤 커밋 SHA로 태그를 붙여 게시하고 digest를 조회하는 것이다. [ECR 정의](../infra/registry/ecr.tf)

후속 조회에서 커밋 `0395795`의 전체 SHA를 태그로 가진 이미지가 확인됐다. 게시된 OCI 이미지 인덱스의 digest는 `sha256:282e9b54088e75c564ce3c62dde89a419edd9667ce7360cf74a68665f8ae3850`이며 `linux/amd64` 이미지가 포함돼 있었다. 같은 시점에 실습 노드 그룹의 워커 한 대가 `Ready`였고 `comments-api`라는 Deployment는 0개였다.

## 같은 Helm 차트로 각자의 이미지를 배포하려면?

이미지 digest는 게시한 매니페스트나 이미지 인덱스 내용의 식별자다. 같은 내용을 그대로 복사하면 다른 레지스트리에서도 같은 digest를 가질 수 있고, 같은 커밋을 다시 빌드해도 결과물이 달라지면 digest도 바뀐다. 프라이빗 ECR에서 이미지를 받을 권한은 IAM으로 따로 부여한다. [Kubernetes 이미지 참조](https://kubernetes.io/docs/concepts/containers/images/)

공용 차트는 `image.repository`와 `image.digest`를 입력받아 `저장소주소@sha256:…`를 만든다. 수동 실습에서는 각자의 값을 주입하고, GitOps에서는 환경별 values 파일에 선택한 digest를 기록해 Argo CD가 동일한 버전을 재현하게 할 수 있다. 임시 차트 사본에서 서로 다른 예시 저장소와 digest 두 쌍으로 렌더링했고, digest를 생략하면 `required` 검사에서 멈추는 것도 확인했다. [Helm values](https://helm.sh/docs/chart_template_guide/values_files/) · [Argo CD의 Helm 설정](https://argo-cd.readthedocs.io/en/stable/user-guide/helm/)
