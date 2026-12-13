terraform {
  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = ">= 0.96.0"
    }
  }
  required_version = ">= 0.13"
}

provider "yandex" {
  zone = "ru-central1-e"
}

resource "yandex_vpc_network" "main" {
  name        = "ipr-network"
  description = "Network for IPR HW"
}

resource "yandex_vpc_subnet" "main" {
  name           = "ipr-subnetwork"
  description    = "Subnetwork for IPR HW"
  v4_cidr_blocks = ["10.10.0.0/24"]
  zone           = "ru-central1-e"
  network_id     = yandex_vpc_network.main.id
}

resource "yandex_compute_disk" "boot-disk1" {
  name     = "boot-disk-vm1"
  type     = "network-hdd"
  zone     = "ru-central1-e"
  size     = 20
  image_id = "fd8ua79tdnnmtsd0fv9h"
}

resource "yandex_compute_instance" "vm-1" {
  name                      = "ipr-vm1"
  allow_stopping_for_update = true
  platform_id               = "standard-v4a"
  zone                      = "ru-central1-e"

  resources {
    cores         = 2
    memory        = 2
    core_fraction = 20
  }

  boot_disk {
    auto_delete = true
    disk_id     = yandex_compute_disk.boot-disk1.id
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.main.id
    nat                = false
    security_group_ids = [yandex_vpc_security_group.vms.id] #добавил для уровня на 8 баллов
  }

  #metadata = {
  #  ssh-keys = "ubuntu:${file(pathexpand("~/.ssh/id_ed25519.pub"))}"
  #}

  scheduling_policy {
    preemptible = true
  }
}

#output "instance_external_ip" {
#  value = yandex_compute_instance.vm-1.network_interface[0].nat_ip_address
#}

output "instance_internal_ip" {
  value = yandex_compute_instance.vm-1.network_interface[0].ip_address
}
#Далее делаем часть на 8-10 баллов
resource "yandex_compute_disk" "boot-disk2" {
  name     = "boot-disk-vm2"
  type     = "network-ssd"
  zone     = "ru-central1-e"
  size     = 10
  image_id = "fd8ua79tdnnmtsd0fv9h"
}

resource "yandex_compute_instance" "vm-2" {
  name                      = "ipr-vm2"
  allow_stopping_for_update = true
  platform_id               = "standard-v4a"
  zone                      = "ru-central1-e"

  resources {
    cores         = 2
    memory        = 2
    core_fraction = 50
  }

  boot_disk {
    auto_delete = true
    disk_id     = yandex_compute_disk.boot-disk2.id
  }

  network_interface {
    subnet_id          = yandex_vpc_subnet.main.id
    nat                = false
    security_group_ids = [yandex_vpc_security_group.vms.id] #добавил для уровня на 8 баллов
  }

  #metadata = {
  #  ssh-keys = "ubuntu:${file(pathexpand("~/.ssh/id_ed25519.pub"))}"
  #}

  scheduling_policy {
    preemptible = true
  }
}

#output "instance2_external_ip" {
#  value = yandex_compute_instance.vm-2.network_interface[0].nat_ip_address
#}

output "instance2_internal_ip" {
  value = yandex_compute_instance.vm-2.network_interface[0].ip_address
}

resource "yandex_alb_target_group" "first" {
  name = "ipr-homework-group"

  target {
    subnet_id  = yandex_vpc_subnet.main.id
    ip_address = yandex_compute_instance.vm-1.network_interface[0].ip_address
  }

  target {
    subnet_id  = yandex_vpc_subnet.main.id
    ip_address = yandex_compute_instance.vm-2.network_interface[0].ip_address
  }
}

resource "yandex_alb_backend_group" "main" {
  name = "ipr-backend-group"
  http_backend {
    name             = "ipr-http-backend"
    weight           = 1
    port             = 80
    target_group_ids = [yandex_alb_target_group.first.id]
    load_balancing_config {
      panic_threshold = 0
    }
    healthcheck {
      timeout             = "3s"
      interval            = "5s"
      healthy_threshold   = 3
      unhealthy_threshold = 3
      http_healthcheck {
        path              = "/"
        expected_statuses = [200]
      }
    }
  }
}

resource "yandex_alb_http_router" "main" {
  name = "ipr-http-router"
}

resource "yandex_alb_virtual_host" "main-ipr" {
  name           = "ipr-virtual-host"
  http_router_id = yandex_alb_http_router.main.id

  route {
    name = "ipr-route"
    http_route {
      http_match {
        http_method = ["GET"]
        path {
          prefix = "/"
        }
      }

      http_route_action {
        backend_group_id = yandex_alb_backend_group.main.id
        timeout          = "60s"
        idle_timeout     = "60s"
      }
    }
  }
}


resource "yandex_alb_load_balancer" "ipr-balancer" {
  name               = "ipr-load-balancer"
  network_id         = yandex_vpc_network.main.id
  security_group_ids = [yandex_vpc_security_group.balancer.id]

  allocation_policy {
    location {
      zone_id   = "ru-central1-e"
      subnet_id = yandex_vpc_subnet.main.id
    }
  }

  listener {
    name = "ipr-http-listener"
    endpoint {
      address {
        external_ipv4_address {
        }
      }
      ports = [80]
    }
    http {
      handler {
        http_router_id = yandex_alb_http_router.main.id
      }
    }
  }
}



resource "yandex_vpc_security_group" "balancer" {
  name        = "balancer-security-group"
  description = "Balancer security group for IPR HW"
  network_id  = yandex_vpc_network.main.id

  egress {
    protocol       = "ANY"
    description    = "Allow all outgoing traffic"
    v4_cidr_blocks = ["0.0.0.0/0"]
    from_port      = 0
    to_port        = 65535
  }

  ingress {
    protocol       = "TCP"
    description    = "Allow incoming HTTP traffic"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port           = 80
  }

  ingress {
    protocol          = "TCP"
    description       = "Load balancer health checks"
    predefined_target = "loadbalancer_healthchecks"
    port              = 30080
  }
}


resource "yandex_vpc_security_group" "vms" {
  name        = "vms-security-group"
  description = "VMS security group for IPR HW"
  network_id  = yandex_vpc_network.main.id

  egress {
    protocol       = "ANY"
    description    = "Allow all outgoing traffic"
    v4_cidr_blocks = ["0.0.0.0/0"]
    from_port      = 0
    to_port        = 65535
  }

  ingress {
    protocol       = "TCP"
    description    = "Allow only SSH"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port           = 22
  }

  ingress {
    protocol          = "TCP"
    description       = "Allow HTTP traffic from load balancer"
    security_group_id = yandex_vpc_security_group.balancer.id
    port              = 80
  }
}
