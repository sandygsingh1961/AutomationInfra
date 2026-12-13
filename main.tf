############################################################
# 3-tier architecture on AWS (cost-optimised)
#
#   Internet
#      |
#   [Tier 1: WEB  - public subnet ]  nginx + React ("Spences App"), Elastic IP
#      |  (also acts as NAT instance for private tiers - saves ~$32/mo vs NAT Gateway)
#   [Tier 2: API  - private subnet]  .NET Core API in Docker  --IAM role--> S3 (images)
#      |
#   [Tier 3: DB   - private subnet]  Windows AMI with SQL Server 2022 Express pre-installed
#
# Approx. cost: web t3.micro ~$7.6 + EIP ~$3.6, api t3.micro ~$7.6,
#               db t3.small (Windows) ~$30, disks ~$10, S3 pay-per-use  => ~US$55/month
############################################################


terraform {
  required_version = ">= 1.10" # use_lockfile (S3 native locking) needs 1.10+

  # Remote state. Bucket is created by ./bootstrap (run that first).
  backend "s3" {
    bucket       = "spences-tfstate-673638568523"
    key          = "spences/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.5"
    }
  }
}

variable "region" { default = "ap-southeast-2" }
variable "name" { default = "spences" }
variable "key_name" { type = string }   # existing EC2 key pair
variable "admin_cidr" { type = string } # your IP, e.g. 203.0.113.10/32
variable "sa_password" {
  type      = string
  sensitive = true
}
variable "db_instance_type" {
  default     = "t3.small" # smallest practical for Windows + SQL Express (2 GB). Use t3.medium for better speed
  description = "EC2 size for the SQL Server VM"
}
variable "web_image" { type = string } # nginx + React build image, port 80
variable "api_image" { type = string } # .NET API image, port 8080

provider "aws" {
  region = var.region
}

module "network" {
  source     = "./modules/network"
  name       = var.name
  admin_cidr = var.admin_cidr
}

module "s3" {
  source = "./modules/s3"
  name   = var.name
}

locals {
  vpc_cidr = "10.0.0.0/16"
  api_ip   = "10.0.2.10"
  db_ip    = "10.0.3.10"

  # private tiers have no public IP: wait until the NAT (web box) gives them internet
  wait_net = <<-SH
    until curl -s -m 5 -o /dev/null https://archive.ubuntu.com; do sleep 5; done
  SH
}

# ---------------- Tier 1: Web (public) + NAT ----------------
module "web" {
  source            = "./modules/instance"
  name              = "${var.name}-web"
  subnet_id         = module.network.web_subnet_id
  sg_id             = module.network.web_sg_id
  key_name          = var.key_name
  private_ip        = "10.0.1.10"
  instance_type     = "t3.micro"
  public_ip         = true
  source_dest_check = false # required for NAT

  user_data = <<-EOT
    #!/bin/bash
    set -e
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io iptables-persistent
    systemctl enable --now docker

    # --- NAT for private subnets ---
    echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-nat.conf
    sysctl -p /etc/sysctl.d/99-nat.conf
    IF=$(ip route show default | awk '{print $5}' | head -1)
    iptables -t nat -A POSTROUTING -o $IF -s ${local.vpc_cidr} -j MASQUERADE
    netfilter-persistent save

    # --- nginx: serve React, proxy /api to the private API tier ---
    mkdir -p /opt/web
    cat > /opt/web/default.conf <<'CONF'
    server {
      listen 80;
      client_max_body_size 20m;
      root /usr/share/nginx/html;
      location / { try_files $uri /index.html; }
      location /api/ {
        proxy_pass http://${local.api_ip}:8080;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      }
    }
    CONF
    docker run -d --name web --restart always -p 80:80 \
      -v /opt/web/default.conf:/etc/nginx/conf.d/default.conf:ro ${var.web_image}
  EOT
}

# NAT route for the private tiers -> through the web instance
resource "aws_route" "private_nat" {
  route_table_id         = module.network.private_route_table_id
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = module.web.primary_network_interface_id
}

# ---------------- Tier 3: Database (private) ----------------
# AWS-provided AMI with SQL Server 2022 Express ALREADY INSTALLED (licence included, free edition)
data "aws_ami" "sql_express" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["Windows_Server-2022-English-Full-SQL_2022_Express-*"]
  }
}

module "db" {
  source        = "./modules/instance"
  name          = "${var.name}-db"
  ami_id        = data.aws_ami.sql_express.id
  subnet_id     = module.network.db_subnet_id
  sg_id         = module.network.db_sg_id
  key_name      = var.key_name
  private_ip    = local.db_ip
  instance_type = var.db_instance_type
  volume_size   = 75 # this AMI snapshot needs >= 75 GB

  depends_on = [aws_route.private_nat]

  # First-boot config of the pre-installed SQL Server: mixed auth, TCP 1433, sa login, AppDb
  user_data = <<-EOT
    <powershell>
    $inst = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\MSSQL16.MSSQLSERVER\MSSQLServer"
    Set-ItemProperty -Path $inst -Name LoginMode -Value 2
    $tcp = "$inst\SuperSocketNetLib\Tcp"
    Set-ItemProperty -Path $tcp -Name Enabled -Value 1
    Set-ItemProperty -Path "$tcp\IPAll" -Name TcpPort -Value "1433"
    Set-ItemProperty -Path "$tcp\IPAll" -Name TcpDynamicPorts -Value ""
    New-NetFirewallRule -DisplayName "SQL Server 1433" -Direction Inbound -Protocol TCP -LocalPort 1433 -Action Allow
    Restart-Service MSSQLSERVER -Force
    Start-Sleep -Seconds 20
    sqlcmd -S localhost -E -Q "ALTER LOGIN sa ENABLE; ALTER LOGIN sa WITH PASSWORD='${var.sa_password}', CHECK_POLICY=OFF; IF DB_ID('AppDb') IS NULL CREATE DATABASE AppDb;"
    </powershell>
  EOT
}

# ---------------- Tier 2: API (private) ----------------
module "api" {
  source           = "./modules/instance"
  name             = "${var.name}-api"
  subnet_id        = module.network.app_subnet_id
  sg_id            = module.network.app_sg_id
  key_name         = var.key_name
  private_ip       = local.api_ip
  instance_type    = "t3.micro"
  instance_profile = module.s3.instance_profile # S3 access via IAM role

  depends_on = [aws_route.private_nat]

  user_data = <<-EOT
    #!/bin/bash
    set -e
    ${local.wait_net}
    apt-get update -y
    apt-get install -y docker.io
    systemctl enable --now docker
    docker run -d --name api --restart always -p 8080:8080 \
      -e ASPNETCORE_URLS=http://+:8080 \
      -e 'ConnectionStrings__DefaultConnection=Server=${local.db_ip},1433;Database=AppDb;User Id=sa;Password=${var.sa_password};TrustServerCertificate=True' \
      -e AWS_REGION=${var.region} \
      -e S3__BucketName=${module.s3.bucket_name} \
      ${var.api_image}
  EOT
}

output "app_url" { value = "http://${module.web.public_ip}" }
output "ssh_web" { value = "ssh -i <key>.pem ubuntu@${module.web.public_ip}   (jump host for api/db)" }
output "api_private_ip" { value = local.api_ip }
output "db_private_ip" { value = local.db_ip }
output "image_bucket" { value = module.s3.bucket_name }
