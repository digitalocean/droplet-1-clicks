#!/bin/bash

# This script runs on first boot of a newly created Droplet
# to prepare the system for PMM3

hostnamectl set-hostname pmm3

systemctl enable docker
systemctl start docker
docker start pmm-server || true
