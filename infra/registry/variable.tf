
variable "aws_region" {
  description = "aws 구성할 리전 위치"
  type        = string
  default     = "ap-northeast-2"

}
variable "repository_name" {
  description = "ecr 레포지토리 이름"
  type        = string
  default     = "comments-api"
}
