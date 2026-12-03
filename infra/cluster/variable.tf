variable "aws_region" {
  description = "aws 구성할 리전 위치"
  type        = string
  default     = "ap-northeast-2"
}

variable "subnets" {
  type = map(object({
    az     = string
    cidr   = string
    public = bool
  }))
  default = {
    "private-a" = { az = "ap-northeast-2a", cidr = "172.31.64.0/20", public = false }
    "private-b" = { az = "ap-northeast-2b", cidr = "172.31.80.0/20", public = false }
    "public-a"  = { az = "ap-northeast-2a", cidr = "172.31.96.0/20", public = true }
    "public-b"  = { az = "ap-northeast-2b", cidr = "172.31.112.0/20", public = true }
  }
}

variable "public_access_cidrs" {
  description = "eks 접속하기 위한 cidr - local.auto.tfvars 파일에서 참조"
  type        = list(string)
  default     = []
  validation {
    condition     = length(var.public_access_cidrs) > 0
    error_message = "EKS 공개 엔드포인트에 접근할 CIDR을 하나 이상 입력하세요."
  }
}
variable "comments_table_name" {
  description = "댓글 앱이 읽고 쓸 DynamoDB 테이블 이름"
  type        = string
  default     = "comments"
}

variable "envoy_node_port" {
  description = "쿠버네티스 게이트웨이 envoy 포트"
  type        = number
  default     = 30080
}

variable "comments_ecr_repository_name" {
  type    = string
  default = "comments-api"
}

variable "comments_secret_name" {
  type    = string
  default = "dev/comments/runtime"
}
