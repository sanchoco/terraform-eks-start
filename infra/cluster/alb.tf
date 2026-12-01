resource "aws_lb_target_group" "envoy" {
  vpc_id      = data.aws_vpc.default.id
  target_type = "instance"
  protocol    = "HTTP"
  port        = var.envoy_node_port
  health_check {
    path    = "/healthz"
    port    = "traffic-port"
    matcher = "200"
  }
}

resource "aws_autoscaling_attachment" "envoy" {
  autoscaling_group_name = aws_eks_node_group.workers.resources[0].autoscaling_groups[0].name
  lb_target_group_arn    = aws_lb_target_group.envoy.arn
}

resource "aws_security_group" "alb" {
  vpc_id      = data.aws_vpc.default.id
  name_prefix = "eks-lab-alb-"
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_egress_rule" "alb_to_envoy" {
  security_group_id            = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = var.envoy_node_port
  to_port                      = var.envoy_node_port
  referenced_security_group_id = aws_eks_cluster.eks.vpc_config[0].cluster_security_group_id
}

resource "aws_vpc_security_group_ingress_rule" "envoy_from_alb" {
  security_group_id            = aws_eks_cluster.eks.vpc_config[0].cluster_security_group_id
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = var.envoy_node_port
  to_port                      = var.envoy_node_port

}

resource "aws_lb" "edge" {
  name_prefix        = "edge-"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = [for name, subnet in aws_subnet.eks : subnet.id if var.subnets[name].public]
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.edge.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.envoy.arn
  }

}
