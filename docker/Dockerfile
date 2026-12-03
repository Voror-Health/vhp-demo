# Ubuntu 24.04 with systemd, to run vhp-demo/install.sh in a container as on a real host (README "In Docker").
FROM ubuntu:24.04
ENV container=docker DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        systemd systemd-sysv dbus ca-certificates curl sudo openssh-server git git-lfs locales tzdata less vim-tiny socat && \
    rm -f /lib/systemd/system/multi-user.target.wants/getty* /etc/ssh/ssh_host_* && \
    systemctl enable ssh && \
    echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ubuntu && chmod 0440 /etc/sudoers.d/ubuntu && \
    printf 'PasswordAuthentication yes\nKbdInteractiveAuthentication no\nPermitRootLogin no\n' > /etc/ssh/sshd_config.d/10-vhp-demo.conf && \
    apt-get clean && rm -rf /var/lib/apt/lists/*
# SSH host keys are made on first boot, not baked into the image.
RUN printf '[Unit]\nDescription=SSH host keys\nBefore=ssh.service\nConditionPathExists=!/etc/ssh/ssh_host_ed25519_key\n[Service]\nType=oneshot\nExecStart=/usr/bin/ssh-keygen -A\n[Install]\nWantedBy=multi-user.target\n' \
        > /etc/systemd/system/ssh-hostkeys.service && systemctl enable ssh-hostkeys
# MySQL listens on 127.0.0.1 only and its users are @localhost / @127.0.0.1. This forwards the container's own address
# to it, so that a published port 3306 works with those users and the install stays as on a real host.
COPY mysql-forward.service /etc/systemd/system/mysql-forward.service
RUN systemctl enable mysql-forward
# Apps, Casdoor, SSH, MySQL
EXPOSE 443 8443 22 3306
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
