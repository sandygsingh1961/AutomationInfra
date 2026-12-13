variable "name" { type = string }
variable "subnet_id" { type = string }
variable "sg_id" { type = string }
variable "key_name" { type = string }
variable "private_ip" { type = string }
variable "user_data" { type = string }
variable "instance_type" { type = string }
variable "volume_size" {
  type    = number
  default = 10
}
variable "public_ip" {
  type    = bool
  default = false
}
variable "source_dest_check" {
  type    = bool
  default = true
}
variable "ami_id" {
  type    = string
  default = null
}
variable "instance_profile" {
  type    = string
  default = null
}

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

resource "aws_instance" "this" {
  ami                    = coalesce(var.ami_id, data.aws_ami.ubuntu.id)
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  private_ip             = var.private_ip
  vpc_security_group_ids = [var.sg_id]
  key_name               = var.key_name
  iam_instance_profile   = var.instance_profile
  source_dest_check      = var.source_dest_check
  user_data              = var.user_data

  root_block_device {
    volume_type = "gp3"
    volume_size = var.volume_size
  }
  tags = { Name = var.name }
}

resource "aws_eip" "this" {
  count    = var.public_ip ? 1 : 0
  instance = aws_instance.this.id
  domain   = "vpc"
}

output "id" { value = aws_instance.this.id }
output "private_ip" { value = aws_instance.this.private_ip }
output "primary_network_interface_id" { value = aws_instance.this.primary_network_interface_id }
output "public_ip" { value = var.public_ip ? aws_eip.this[0].public_ip : null }
