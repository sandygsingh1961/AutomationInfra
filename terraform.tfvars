region     = "ap-southeast-2"
key_name   = "spenceskeypair"
admin_cidr = "202.94.161.26/32" # this machine's public IP (SSH access only)

sa_password = "lmYApYpEbQPpP2pMAa1!"
# Placeholder images - replace with your own images when ready
web_image = "nginx:alpine"
api_image = "mcr.microsoft.com/dotnet/samples:aspnetapp"
