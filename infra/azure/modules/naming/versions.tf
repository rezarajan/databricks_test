terraform {
  required_version = ">= 1.6.0"

  required_providers {
    # No provider instantiation here (reusable module) — only version pin.
    # This module is pure locals/outputs and needs no provider at all, but we
    # pin terraform core version for consistency across modules.
  }
}
