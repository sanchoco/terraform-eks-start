resource "aws_subnet" "eks" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = each.value.az
  cidr_block        = each.value.cidr
  tags = {
    Name = each.key
  }
  for_each = var.subnets

}
