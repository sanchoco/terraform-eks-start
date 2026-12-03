
resource "aws_eks_node_group" "workers" {
  cluster_name    = aws_eks_cluster.eks.name
  node_group_name = "eks-lab-workers"
  node_role_arn   = aws_iam_role.node_role.arn
  subnet_ids = [
    aws_subnet.eks["private-a"].id,
    aws_subnet.eks["private-b"].id,
  ]
  instance_types = ["t3.medium"]
  depends_on     = [aws_iam_role_policy_attachment.eks_node_role_policy_attachment]
  scaling_config {
    min_size     = 1
    max_size     = 2
    desired_size = 2
  }
}
