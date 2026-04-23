#!/usr/bin/env zx

import { fileURLToPath } from "url";
import path from "path";
import fs from "fs";
import { $, cd } from "zx";
$.verbose = true;

export const name = "llm-d (EPP + P/D)";
const __filename = fileURLToPath(import.meta.url);
const DIR = path.dirname(__filename);
let BASE_DIR;
let config;
let utils;

export async function init(_BASE_DIR, _config, _utils) {
  BASE_DIR = _BASE_DIR;
  config = _config;
  utils = _utils;
}

export async function install() {
  const requiredEnvVars = ["HF_TOKEN"];
  utils.checkRequiredEnvVars(requiredEnvVars);

  const helmfilePath = path.join(DIR, "helmfile.yaml");
  if (!fs.existsSync(helmfilePath)) {
    throw new Error(`helmfile.yaml not found at ${helmfilePath}`);
  }

  console.log("Installing llm-d stack (infra + EPP + model servers)...");

  // Namespace and HF secret are created by Terraform (llm-d.tf) when enable_llm_d=true.
  // Verify they exist before deploying Helm releases.
  try {
    await $`kubectl get namespace llm-d`;
  } catch {
    console.log("Creating llm-d namespace (Terraform may not have created it yet)...");
    await $`kubectl create namespace llm-d --dry-run=client -o yaml | kubectl apply -f -`;
  }

  try {
    await $`kubectl get secret llm-d-hf-token -n llm-d`;
  } catch {
    console.log("Creating HF token secret in llm-d namespace...");
    await $`kubectl create secret generic llm-d-hf-token -n llm-d --from-literal=HF_TOKEN=${process.env.HF_TOKEN} --dry-run=client -o yaml | kubectl apply -f -`;
  }

  cd(DIR);
  await $`helmfile apply`;

  console.log("llm-d stack installed successfully.");
  console.log("");
  console.log("To register in LiteLLM, add this model via the LiteLLM UI or API:");
  console.log("  model_name: llm-d/qwen3-32b-fp8");
  console.log("  api_base:   http://llm-d-gateway.llm-d.svc.cluster.local:80/v1");
}

export async function uninstall() {
  console.log("Uninstalling llm-d stack...");
  try {
    cd(DIR);
    await $`helmfile destroy`;
  } catch (error) {
    console.log("helmfile destroy failed (may already be removed):", error.message);
  }
  console.log("llm-d stack uninstalled.");
}
