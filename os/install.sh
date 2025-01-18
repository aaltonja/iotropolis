# ****** 
# Ubuntu Server 24.04 LTS used as OS
# The RPi 5 case is Argon One V3

# Update and upgrade
sudo apt update && sudo apt upgrade -y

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

microk8s enable hostpath-storage

sudo usermod -a -G microk8s $USER

microk8s status --wait-ready

alias kubectl='microk8s kubectl'

kubectl get nodes

# Config HA cluster if more than one Pi is used

# *******
# Sonoff Zigbee 3.0 USB Dongle Plus V2 - Zigbee coordinator
# *******

# The time of writing this the coordinator's firmware were 6.x.x where the required version is 7.4.x
# See for more details:
# https://www.zigbee2mqtt.io/guide/adapters/emberznet.html
# https://darkxst.github.io/silabs-firmware-builder/
