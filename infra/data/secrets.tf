resource "aws_secretsmanager_secret" "comments_runtime" {
  name        = var.comments_secret_name
  description = "comments 서버 시크릿 저장소"
}
