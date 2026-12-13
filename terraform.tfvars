region     = "ap-southeast-2"
key_name   = "spenceskeypair"
admin_cidr = "0.0.0.0/0" # SSH open to the world (GitHub runners)

sa_password = "lmYApYpEbQPpP2pMAa1!"
# Placeholder images - replace with your own images when ready
web_image = "nginx:alpine"
api_image = "mcr.microsoft.com/dotnet/samples:aspnetapp"
