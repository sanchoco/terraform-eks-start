# EKS 실습 인프라 종료 계획

**2026-12-03 검증 결과 · EKS 종료와 Jenkins EBS 볼륨 삭제를 확인했다.** 세 Terraform 루트의 state는 모두 비어 있다. 실습 시크릿은 삭제 예약 상태이며, 기본 VPC와 기존 인터넷 게이트웨이는 계획대로 유지됐다. [AWS CLI 검증 기록](../histories/2026-12-03-teardown.md)

```mermaid
flowchart TD
    A["대상 계정·리전과 실습 자원 식별자 확인"] --> B["Jenkins 신규 빌드와 Argo CD 자동 배포 중단"]
    B --> C["앱과 Gateway 정리 · Jenkins PVC와 실제 EBS 처리"]
    C --> D["infra/cluster 정리 · EKS, 워커, ALB, WAF, NAT, EIP"]
    D --> E["infra/registry · 이미지 비우기 → 저장소 삭제"]
    D --> F["infra/data · 댓글 테이블 삭제와 시크릿 삭제 예약"]
    E --> G["AWS 잔여 자원과 다음 날 이후 비용 확인"]
    F --> G
```

## 1. 삭제 전 확인한 범위

저장소 루트에서 각 Terraform 루트의 `plan -destroy`를 실행한 결과다. 숫자는 Terraform이 관리하는 객체 수다. 워커 인스턴스나 Jenkins 볼륨처럼 다른 서비스가 생성한 자원은 별도로 확인한다.

| 소유자 | 이번 미리보기 | 주요 대상 |
| --- | --- | --- |
| `infra/cluster` | 추가 0 · 변경 0 · 삭제 **47** | EKS, 관리형 노드 그룹, 애드온, Pod Identity와 IAM, 공개 ALB·대상 그룹·WAF, NAT 게이트웨이·EIP, 실습 서브넷 4개와 라우팅, S3 게이트웨이 엔드포인트 |
| `infra/registry` | 추가 0 · 변경 0 · 삭제 **1** | `comments-api` ECR 저장소. AWS에서 이미지 항목 **11개**를 확인했다. |
| `infra/data` | 추가 0 · 변경 0 · 삭제 **2** | DynamoDB `comments`와 Secrets Manager `dev/comments/runtime` |
| Kubernetes / EBS CSI | Terraform 집계 밖 | Helm 릴리스 6개. 유일한 PVC는 `jenkins/jenkins`이고 **8Gi, Bound, 회수 정책 Delete**다. |

공개 ALB는 Terraform 소유다. Envoy 프록시는 `NodePort`이고, 조회 시 Kubernetes의 `LoadBalancer` Service와 Ingress는 0개였다. 기본 VPC와 기존 인터넷 게이트웨이는 `data`로 참조하는 공유 자원이다. S3 엔드포인트가 삭제돼도 S3 버킷은 삭제 대상에 들어가지 않는다. [네트워크 정의](../infra/cluster/vpc.tf) · [ALB 정의](../infra/cluster/alb.tf) · [EKS 공식 종료 절차](https://docs.aws.amazon.com/eks/latest/userguide/delete-cluster.html)

## 2. 데이터별 폐기 범위

| 대상 | 처리 방법과 확인 기준 |
| --- | --- |
| Jenkins 작업·빌드 이력·클러스터 내 자격 증명 | 신규 빌드를 중단한 뒤 릴리스와 PVC를 정리한다. PV에 연결됐던 8Gi EBS가 실제로 삭제됐는지 확인한다. |
| DynamoDB 댓글 | `infra/data`에서 `comments` 테이블과 항목을 함께 삭제한다. 실습 테이블의 기존 온디맨드 백업 또는 AWS Backup 복구 지점이 있다면 소유 범위를 대조해 정리한다. |
| ECR 이미지 | `comments-api` 저장소의 태그 있는 이미지와 태그 없는 이미지를 모두 비운 뒤 저장소를 삭제한다. Git에 기록된 digest는 배포 이력으로 남는다. |
| 실습 시크릿 | `dev/comments/runtime`은 기존 Terraform 설정대로 **30일 복구 기간을 두고 삭제 예약**한다. 예약 중에는 일반 조회가 중단되며 보관 요금은 없다. 기간이 지난 뒤 최종 삭제를 확인한다. [AWS 삭제·복구 동작](https://docs.aws.amazon.com/secretsmanager/latest/userguide/manage_delete-secret.html) |
| Prometheus·Grafana | 시계열과 UI에서만 편집한 내용은 클러스터와 함께 폐기한다. 대시보드 JSON과 배포 설정은 Git에서 다시 사용할 수 있다. |

## 3. 클러스터가 살아 있을 때 정리할 순서

1. **대상과 식별자 기록.** `aws sts get-caller-identity`로 계정을 직접 확인하고, `eks-lab-dev` 컨텍스트와 `ap-northeast-2` 리전을 사용한다. 세 루트의 기존 로컬 state를 확보하고, Jenkins PV의 `spec.csi.volumeHandle`, 실습 ALB·NAT·EIP 등 삭제 후 대조할 식별자는 비공개로 기록한다. 종료 시점에 PVC와 LoadBalancer Service 목록을 다시 조회한다.
2. **다시 배포하는 주체 중단.** Jenkins 신규 빌드·트리거를 중단하고 진행 중인 빌드가 끝났는지 확인한다. Argo CD의 `comments-api` 자동 동기화를 끄거나 Application을 먼저 정리한다. 확인 당시 Application에는 삭제 finalizer가 없었고 `comments/comments-api` Helm 릴리스도 남아 있었다. Application을 지운 뒤에도 앱 리소스가 남을 수 있다.
3. **컨트롤러가 살아 있을 때 담당 리소스 정리.** 댓글 릴리스와 남은 HTTPRoute·ExternalSecret·SecretStore 등 실습 객체를 정리한다. Envoy Gateway의 `edge` Gateway와 경로를 지우고 프록시 Service가 사라졌는지 확인한 뒤 `envoy-gateway-system/eg`를 내린다. ESO가 ExternalSecret 삭제를 처리한 뒤 `external-secrets/external-secrets`를, 댓글 ServiceMonitor 정리 후 `monitoring/monitoring`을 내린다. Application 정리가 끝나면 `argocd/argocd`도 내릴 수 있다. 종료일에 새로운 LoadBalancer Service나 Ingress가 있으면 해당 컨트롤러로 먼저 정리하고 AWS 로드밸런서 삭제까지 기다린다.
4. **Jenkins EBS 처리.** `jenkins/jenkins` Helm 릴리스를 내리고 PVC가 남으면 해당 PVC를 삭제한다. `Delete` 정책이므로 **워커·EBS CSI 드라이버·IAM이 살아 있는 동안** PVC/PV가 사라지고 기록한 EBS 볼륨이 실제로 삭제됐는지 확인한다. `available` 상태의 볼륨은 아직 존재한다. [Jenkins StorageClass](../deploy/jenkins/storageclass.yaml) · [Kubernetes 볼륨 회수 정책](https://kubernetes.io/docs/concepts/storage/persistent-volumes/#reclaiming)

조회 명령은 저장소 루트에서 실행한다.

```bash
helm list --kube-context eks-lab-dev -A
kubectl --context eks-lab-dev get pvc -A
kubectl --context eks-lab-dev get pv \
  -o 'custom-columns=NS:.spec.claimRef.namespace,CLAIM:.spec.claimRef.name,RECLAIM:.spec.persistentVolumeReclaimPolicy,VOLUME:.spec.csi.volumeHandle'
kubectl --context eks-lab-dev get svc -A --field-selector spec.type=LoadBalancer
kubectl --context eks-lab-dev get ingress -A
```

## 4. Terraform 종료 순서

**클러스터가 먼저다.** `infra/cluster`는 IAM 정책을 구성할 때 ECR·DynamoDB·시크릿을 이름으로 조회한다. 저장소와 데이터를 먼저 지우면 클러스터의 계획을 다시 만들 때 조회가 실패할 수 있다. 세 루트의 state는 각각 독립적이다.

| 순서 | 실행일에 검토할 명령 | 적용 전 확인 |
| --- | --- | --- |
| 1 | `terraform -chdir=infra/cluster plan -destroy -out=teardown.tfplan` | Jenkins EBS 삭제를 확인하고, 계획의 ALB·WAF·노드 그룹·EKS·NAT·EIP 등이 실습 소유인지 대조한다. |
| 2 | `terraform -chdir=infra/registry plan -destroy -out=teardown.tfplan` | 현재 구성은 비어 있는 저장소를 삭제한다. `comments-api`의 이미지 항목이 0개인지 확인한 뒤 저장소 삭제를 적용한다. [ECR 저장소 삭제 조건](https://docs.aws.amazon.com/AmazonECR/latest/userguide/repository-delete.html) |
| 3 | `terraform -chdir=infra/data plan -destroy -out=teardown.tfplan` | 삭제 대상이 실습 테이블과 시크릿 2개인지 확인한다. 적용 후 테이블 삭제와 시크릿의 삭제 예약을 각각 확인한다. |

실행일에 각 plan의 대상을 대조한 다음, 같은 디렉터리를 지정해 `terraform -chdir=infra/cluster apply teardown.tfplan`과 같은 방식으로 **해당 루트만** 적용한다. 저장된 plan을 적용하면 즉시 삭제가 시작된다. 이 파일과 state는 Git에 올리지 않는다. 중간에 실패하면 남은 의존성과 AWS 상태를 확인하고 새 plan을 만든다. [Terraform 계획과 적용](https://developer.hashicorp.com/terraform/cli/commands/plan)

## 5. 종료 완료 기준

- **Terraform** — 세 루트 모두 `terraform state list`가 비어 있다.
- **서울 리전의 AWS 실물** — 실습 EKS·워커 EC2/ASG·ALB·대상 그룹·WAF·NAT·ECR 저장소·DynamoDB 테이블이 삭제됐고, NAT EIP 할당이 해제됐는지 확인한다. Jenkins EBS와 워커 루트 볼륨, ENI, CloudWatch 로그 그룹, 기존 스냅샷·백업은 식별자로 실습 소유임을 확인해 잔여분을 정리한다. 시크릿은 복구 기간 동안 삭제 예약 상태가 정상이다.
- **비용** — 종료 시각을 기록하고 다음 날 이후 Cost Explorer에서 해당 기간의 리전·서비스별 사용량을 확인한다. 종료 전 사용료가 뒤늦게 반영될 수 있으므로 사용 일자와 남은 자원을 대조한다. [Cost Explorer 데이터 갱신 주기](https://docs.aws.amazon.com/cost-management/latest/userguide/ce-what-is.html)

## 남은 Jenkins EBS 볼륨 삭제

클러스터 종료 후에는 AWS CLI로 볼륨을 직접 정리할 수 있다. 실습 계정에서 아래 명령을 실행하면 클러스터와 Jenkins PVC 태그가 모두 일치하는 볼륨을 조회한다.

```bash
aws ec2 describe-volumes --region ap-northeast-2 \
  --filters 'Name=tag:kubernetes.io/cluster/eks-lab-dev,Values=owned,shared' \
            'Name=tag:kubernetes.io/created-for/pvc/namespace,Values=jenkins' \
            'Name=tag:kubernetes.io/created-for/pvc/name,Values=jenkins' \
  --query 'Volumes[].{ID:VolumeId,GiB:Size,Type:VolumeType,State:State,Attached:length(Attachments)}' \
  --output table
```

첫 점검에서는 `gp3` 8 GiB, `available`, 연결 0인 행이 한 개였다. 이처럼 대상이 확인되면 해당 행의 ID를 아래 변수에 넣어 삭제한다. 이번 실습의 최종 조회 결과는 0개였다.

```bash
VOLUME_ID='위에서 확인한 vol-로 시작하는 ID'
aws ec2 delete-volume --region ap-northeast-2 --volume-id "$VOLUME_ID" &&
  aws ec2 wait volume-deleted --region ap-northeast-2 --volume-ids "$VOLUME_ID" &&
  echo 'Jenkins EBS 볼륨 삭제 확인'
```

마지막 메시지는 삭제 요청과 완료 대기가 모두 성공했을 때 표시된다. 같은 태그로 다시 조회해 남은 볼륨이 0개인지 확인할 수 있다. [AWS CLI 볼륨 삭제](https://docs.aws.amazon.com/cli/latest/reference/ec2/delete-volume.html) · [삭제 완료 대기](https://docs.aws.amazon.com/cli/latest/reference/ec2/wait/volume-deleted.html)
