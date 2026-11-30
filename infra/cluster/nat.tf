
resource "aws_eip" "nat" {
  domain = "vpc"

}

resource "aws_nat_gateway" "egress" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.eks["public-a"].id
}
