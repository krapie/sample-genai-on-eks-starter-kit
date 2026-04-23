

resource "aws_security_group" "efa" {
  count       = var.enable_llm_d ? 1 : 0
  name_prefix = "${var.name}-efa-"
  vpc_id      = var.vpc_id

  ingress {
    description = "EFA: all traffic from self"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  egress {
    description = "EFA: all traffic to self"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  egress {
    description = "Internet access for model downloads"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "${var.name}-efa" }
}


resource "aws_placement_group" "llm_d" {
  count    = var.enable_llm_d ? 1 : 0
  name     = "${var.name}-llm-d"
  strategy = "cluster"
}


data "aws_eks_cluster" "this" {
  count = var.enable_llm_d ? 1 : 0
  name  = module.eks.cluster_name
}

data "aws_subnets" "llm_d" {
  count = var.enable_llm_d ? 1 : 0
  filter {
    name   = "subnet-id"
    values = var.subnet_ids
  }
  filter {
    name   = "availability-zone"
    values = ["us-west-2d"]
  }
}

data "aws_ssm_parameter" "eks_gpu_ami" {
  count = var.enable_llm_d ? 1 : 0
  name  = "/aws/service/eks/optimized-ami/${var.eks_cluster_version}/amazon-linux-2023/x86_64/nvidia/recommended/image_id"
}

resource "aws_launch_template" "llm_d_efa" {
  count         = var.enable_llm_d ? 1 : 0
  name_prefix   = "${var.name}-llm-d-efa-"
  image_id      = data.aws_ssm_parameter.eks_gpu_ami[0].value
  instance_type = var.llm_d_gpu_instance_type

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size = 200
      volume_type = "gp3"
      encrypted   = true
    }
  }

  network_interfaces {
    device_index                = 0
    network_card_index          = 0
    associate_public_ip_address = false
    interface_type              = "efa"
    security_groups = [
      module.eks.node_security_group_id,
      aws_security_group.efa[0].id
    ]
    delete_on_termination = true
  }

  user_data = base64encode(<<-USERDATA
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="BOUNDARY"

--BOUNDARY
Content-Type: text/x-shellscript; charset="us-ascii"

#!/bin/bash
echo 2560 > /proc/sys/vm/nr_hugepages
sysctl -w vm.nr_hugepages=2560

--BOUNDARY
Content-Type: application/node.eks.aws

---
apiVersion: node.eks.aws/v1alpha1
kind: NodeConfig
spec:
  cluster:
    name: ${module.eks.cluster_name}
    apiServerEndpoint: ${module.eks.cluster_endpoint}
    certificateAuthority: ${module.eks.cluster_certificate_authority_data}
    cidr: ${data.aws_eks_cluster.this[0].kubernetes_network_config[0].service_ipv4_cidr}
  kubelet:
    config:
      maxPods: 110
    flags:
      - --node-labels=node-role=llm-d-gpu,nvidia.com/gpu.present=true,llm-d.ai/inference-serving=true
      - --register-with-taints=nvidia.com/gpu=true:NoSchedule

--BOUNDARY--
  USERDATA
  )

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.name}-llm-d-gpu" }
  }

  lifecycle { create_before_destroy = true }
}


resource "aws_iam_role" "llm_d_node" {
  count = var.enable_llm_d ? 1 : 0
  name  = "${var.name}-llm-d-node"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "llm_d_node_worker" {
  count      = var.enable_llm_d ? 1 : 0
  role       = aws_iam_role.llm_d_node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
}

resource "aws_iam_role_policy_attachment" "llm_d_node_cni" {
  count      = var.enable_llm_d ? 1 : 0
  role       = aws_iam_role.llm_d_node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

resource "aws_iam_role_policy_attachment" "llm_d_node_ecr" {
  count      = var.enable_llm_d ? 1 : 0
  role       = aws_iam_role.llm_d_node[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}


resource "aws_eks_node_group" "llm_d_gpu" {
  count           = var.enable_llm_d ? 1 : 0
  cluster_name    = module.eks.cluster_name
  node_group_name = "llm-d-gpu"
  node_role_arn   = aws_iam_role.llm_d_node[0].arn
  subnet_ids      = var.subnet_ids

  scaling_config {
    desired_size = var.llm_d_gpu_node_count
    max_size     = var.llm_d_gpu_node_count
    min_size     = 0
  }

  capacity_type = "ON_DEMAND"

  launch_template {
    id      = aws_launch_template.llm_d_efa[0].id
    version = aws_launch_template.llm_d_efa[0].latest_version
  }

  labels = {
    "node-role"                  = "llm-d-gpu"
    "nvidia.com/gpu.present"     = "true"
    "llm-d.ai/inference-serving" = "true"
  }

  taint {
    key    = "nvidia.com/gpu"
    value  = "true"
    effect = "NO_SCHEDULE"
  }

  depends_on = [
    module.eks,
    aws_iam_role_policy_attachment.llm_d_node_worker,
    aws_iam_role_policy_attachment.llm_d_node_cni,
    aws_iam_role_policy_attachment.llm_d_node_ecr,
  ]
}


resource "helm_release" "efa_device_plugin" {
  count      = var.enable_llm_d ? 1 : 0
  name       = "aws-efa-k8s-device-plugin"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-efa-k8s-device-plugin"
  namespace  = "kube-system"
  version    = "v0.5.7"
  wait       = false

  set {
    name  = "tolerations[0].key"
    value = "nvidia.com/gpu"
  }
  set {
    name  = "tolerations[0].operator"
    value = "Exists"
  }
  set {
    name  = "tolerations[0].effect"
    value = "NoSchedule"
  }
  set {
    name  = "tolerations[1].key"
    value = "eks.amazonaws.com/compute-type"
  }
  set {
    name  = "tolerations[1].operator"
    value = "Equal"
  }
  set {
    name  = "tolerations[1].value"
    value = "auto"
  }
  set {
    name  = "tolerations[1].effect"
    value = "NoSchedule"
  }

  depends_on = [module.eks]
}


resource "helm_release" "nvidia_device_plugin" {
  count      = var.enable_llm_d ? 1 : 0
  name       = "nvidia-device-plugin"
  repository = "https://nvidia.github.io/k8s-device-plugin"
  chart      = "nvidia-device-plugin"
  namespace  = "kube-system"
  version    = "0.17.0"

  set {
    name  = "tolerations[0].key"
    value = "nvidia.com/gpu"
  }
  set {
    name  = "tolerations[0].operator"
    value = "Exists"
  }
  set {
    name  = "tolerations[0].effect"
    value = "NoSchedule"
  }
  set {
    name  = "gfd.enabled"
    value = "true"
  }

  depends_on = [module.eks]
}


resource "null_resource" "gateway_api_crds" {
  count = var.enable_llm_d ? 1 : 0

  provisioner "local-exec" {
    command = <<-EOT
      kubectl apply -k "https://github.com/kubernetes-sigs/gateway-api/config/crd/?ref=v1.5.1"
      kubectl apply -k "https://github.com/kubernetes-sigs/gateway-api-inference-extension/config/crd/?ref=v1.4.0"
    EOT
  }

  depends_on = [module.eks]
}


resource "helm_release" "istio_base" {
  count            = var.enable_llm_d ? 1 : 0
  name             = "istio-base"
  repository       = "https://istio-release.storage.googleapis.com/charts"
  chart            = "base"
  namespace        = "istio-system"
  version          = "1.29.1"
  create_namespace = true

  depends_on = [null_resource.gateway_api_crds]
}

resource "helm_release" "istiod" {
  count      = var.enable_llm_d ? 1 : 0
  name       = "istiod"
  repository = "https://istio-release.storage.googleapis.com/charts"
  chart      = "istiod"
  namespace  = "istio-system"
  version    = "1.29.1"

  set {
    name  = "meshConfig.defaultConfig.proxyMetadata.ENABLE_GATEWAY_API_INFERENCE_EXTENSION"
    value = "true"
  }
  set {
    name  = "pilot.env.ENABLE_GATEWAY_API_INFERENCE_EXTENSION"
    value = "true"
  }

  depends_on = [helm_release.istio_base]
}


resource "kubernetes_namespace" "llm_d" {
  count = var.enable_llm_d ? 1 : 0
  metadata {
    name = "llm-d"
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "llm-d.ai/inference-serving"   = "true"
    }
  }

  depends_on = [module.eks]
}

resource "kubernetes_secret" "llm_d_hf_token" {
  count = var.enable_llm_d ? 1 : 0
  metadata {
    name      = "llm-d-hf-token"
    namespace = kubernetes_namespace.llm_d[0].metadata[0].name
  }
  data = { HF_TOKEN = var.hf_token }
  type = "Opaque"
}


resource "kubectl_manifest" "llm_d_gateway" {
  count     = var.enable_llm_d ? 1 : 0
  yaml_body = <<-YAML
    apiVersion: gateway.networking.k8s.io/v1
    kind: Gateway
    metadata:
      name: llm-d-gateway
      namespace: llm-d
      annotations:
        networking.istio.io/service-type: "ClusterIP"
    spec:
      gatewayClassName: istio
      listeners:
        - name: http
          port: 80
          protocol: HTTP
          allowedRoutes:
            namespaces:
              from: Same
  YAML

  depends_on = [helm_release.istiod, kubernetes_namespace.llm_d, module.eks_blueprints_addons_core]
}


resource "kubectl_manifest" "llm_d_httproute" {
  count     = var.enable_llm_d ? 1 : 0
  yaml_body = <<-YAML
    apiVersion: gateway.networking.k8s.io/v1
    kind: HTTPRoute
    metadata:
      name: llm-d-route
      namespace: llm-d
    spec:
      parentRefs:
        - name: llm-d-gateway
          namespace: llm-d
      rules:
        - matches:
            - path:
                type: PathPrefix
                value: /v1
          backendRefs:
            - group: inference.networking.k8s.io
              kind: InferencePool
              name: gaie-pd
              port: 8000
  YAML

  depends_on = [kubectl_manifest.llm_d_gateway]
}
