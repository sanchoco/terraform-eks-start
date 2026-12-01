resource "aws_subnet" "eks" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = each.value.az
  cidr_block        = each.value.cidr
  tags = merge({
    Name = each.key
    },
    each.value.public ? { "kubernetes.io/role/elb" = "1" } : {}
  )
  for_each = var.subnets

}
