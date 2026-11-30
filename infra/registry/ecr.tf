resource "aws_ecr_repository" "comments" {
  name                 = var.repository_name
  image_tag_mutability = "IMMUTABLE"
}

output "repository_url" {
  value = aws_ecr_repository.comments.repository_url
}
