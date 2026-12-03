resource "aws_iam_role" "eks_role" {
  name = "eks_role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "eks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "eks_role_policy_attachment" {
  role       = aws_iam_role.eks_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_iam_role" "node_role" {
  name = "eks_node_role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "eks_node_role_policy_attachment" {
  for_each = toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEC2ContainerRegistryPullOnly",
    "AmazonEKS_CNI_Policy",
  ])
  role       = aws_iam_role.node_role.name
  policy_arn = "arn:aws:iam::aws:policy/${each.value}"
}

resource "aws_iam_role" "comments_app" {
  name = "comments-api-dev"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = ["sts:AssumeRole", "sts:TagSession"]
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "pods.eks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "comments_table_access" {
  name = "comments-table-access"
  role = aws_iam_role.comments_app.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem", "dynamodb:Scan"]
        Resource = data.aws_dynamodb_table.comments.arn
      }
    ]
  })
}


data "aws_dynamodb_table" "comments" {
  name = var.comments_table_name
}

resource "aws_eks_pod_identity_association" "comments_app" {
  cluster_name    = aws_eks_cluster.eks.name
  namespace       = "comments"
  service_account = "comments-api"
  role_arn        = aws_iam_role.comments_app.arn
}

resource "aws_iam_role" "jenkins" {
  name = "jenkins_role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = ["sts:AssumeRole", "sts:TagSession"]
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "pods.eks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "jenkins" {
  for_each = toset([
    "AmazonEBSCSIDriverPolicyV2",
  ])
  role       = aws_iam_role.jenkins.name
  policy_arn = "arn:aws:iam::aws:policy/${each.value}"
}

resource "aws_eks_pod_identity_association" "jenkins" {
  cluster_name    = aws_eks_cluster.eks.name
  namespace       = "kube-system"
  service_account = "ebs-csi-controller-sa"
  role_arn        = aws_iam_role.jenkins.arn
}

data "aws_ecr_repository" "comments" {
  name = var.comments_ecr_repository_name
}

resource "aws_iam_role" "comments_ci" {
  name = "comments-ci-ecr-push"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = ["sts:AssumeRole", "sts:TagSession"]
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "pods.eks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "comments_ci_ecr_push" {
  name = "comments-ci"
  role = aws_iam_role.comments_ci.id
  policy = jsonencode({
    Version : "2012-10-17"
    Statement = [
      {
        Action : ["ecr:GetAuthorizationToken"]
        Effect   = "Allow"
        Sid      = ""
        Resource = "*"
      },
      {
        Action : [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage"
        ]
        Effect   = "Allow"
        Sid      = ""
        Resource = data.aws_ecr_repository.comments.arn
      }
    ]
  })
}

resource "aws_eks_pod_identity_association" "comments_ci" {
  cluster_name    = aws_eks_cluster.eks.name
  namespace       = "jenkins"
  service_account = "comments-ci"
  role_arn        = aws_iam_role.comments_ci.arn
}

data "aws_secretsmanager_secret" "comments_runtime" {
  name = var.comments_secret_name
}

resource "aws_iam_role" "external_secrets" {
  name = "${aws_eks_cluster.eks.name}-external-secrets"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = ["sts:AssumeRole", "sts:TagSession"]
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "pods.eks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "external_secrets_read" {
  role = aws_iam_role.external_secrets.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = data.aws_secretsmanager_secret.comments_runtime.arn
      }
    ]
  })
}

resource "aws_eks_pod_identity_association" "external_secrets" {
  cluster_name    = aws_eks_cluster.eks.name
  namespace       = "external-secrets"
  service_account = "external-secrets"
  role_arn        = aws_iam_role.external_secrets.arn
}
