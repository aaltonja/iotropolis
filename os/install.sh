# ******
# On local machine you may want to add
# new entry to ~/.ssh/config file
# Host <hostname>
#     HostName <ip>
#     User <username>
#     AddKeysToAgent yes
#     IdentityFile ~/.ssh/<private_key>


# ****** 
# Ubuntu Server 24.04 LTS used as OS
# The RPi 5 case is Argon One V3

# Update and upgrade
sudo apt update && sudo apt upgrade -y

# Possibly need to reboot - READ the output logs!
sudo reboot

# *******
# Install Argon One V3 case specific things
# 
# Manual:
# https://cdn.shopify.com/s/files/1/0556/1660/2177/files/FOR_WEB_INSTRUCTION_MANUAL_AR1_V3_PI_5_20240909.pdf?v=1725868151
# *******

# Optimize the power and boot from NVMe if Raspberry Pi OS
# curl https://download.argon40.com/argon-eeprom.sh | bash

# Install control script and config default settings
# and follow the instructions to alter the settings
curl https://download.argon40.com/argon1.sh | bash

# Update Argon case firmware based on manual's instructions

# *******
# Install MicroK8s
# *******

sudo apt update && sudo apt upgrade -y

sudo snap install microk8s --classic

sudo usermod -a -G microk8s $USER

microk8s enable hostpath-storage

microk8s status --wait-ready

echo 'alias kubectl="microk8s kubectl"' >> ~/.bash_aliases

source ~./bashrc

kubectl get nodes

microk8s config > microk8s-kubeconfig.yaml

scp pi:/home/ubuntu/microk8s-kubeconfig.yaml ~/Desktop

sudo ufw status

sudo ufw enable

sudo ufw allow 22/tcp
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp

sudo ufw allow 16443/tcp # for k8s (verify from config or using kubectl cluster-info etc.)

sudo ufw status

# I like to use ZSH and oh-my-zsh
sudo apt install zsh
zsh --version
# Install oh-my-zsh https://github.com/ohmyzsh/ohmyzsh

# Install Docker from i.e https://docs.docker.com/engine/install/ubuntu/
# and follow instructions

# Run cloudflared to enable tunneling to the cluster
docker run -d --restart always cloudflare/cloudflared:2025.1.0 tunnel --no-autoupdate run --token <get-value-from-cloudflare-dashboard>

# Config HA cluster if more than one Pi is used

# *******
# Sonoff Zigbee 3.0 USB Dongle Plus V2 - Zigbee coordinator
# *******

# The time of writing this the coordinator's firmware were 6.x.x where the required version is 7.4.x
# See for more details:
# https://www.zigbee2mqtt.io/guide/adapters/emberznet.html
# https://darkxst.github.io/silabs-firmware-builder/
