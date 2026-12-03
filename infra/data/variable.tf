variable "table_name" {
  description = "댓글을 저장할 DynamoDB 테이블 이름"
  type        = string
  default     = "comments"
}

variable "aws_region" {
  description = "aws 구성할 리전 위치"
  type        = string
  default     = "ap-northeast-2"

}
variable "comments_secret_name" {
  type    = string
  default = "dev/comments/runtime"
}
