resource "aws_eks_cluster" "eks" {
  name     = "eks-lab-dev"
  role_arn = aws_iam_role.eks_role.arn
  depends_on = [
    aws_iam_role_policy_attachment.eks_role_policy_attachment
  ]
  vpc_config {
    subnet_ids              = [aws_subnet.eks["private-a"].id, aws_subnet.eks["private-b"].id]
    endpoint_private_access = true
    endpoint_public_access  = true
    public_access_cidrs     = var.public_access_cidrs
  }
}
