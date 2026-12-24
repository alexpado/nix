# NixOS configurations

This repository configures three NixOS machines: `devexmachina`, the main
workstation; `freya-lab`, a dedicated lab laptop; and `server-test`, a
headless virtual machine.

See the [detailed guide](docs/guide.md) for installation, updates and recovery.

## Optional setup after installation

On either workstation:

- [Assign workspaces to displays](docs/guide.md#desktop-and-migration-notes).
  Connect your monitors and run `umbriel outputs` to identify them.
- [Set up a YubiKey](docs/guide.md#authentication-and-recovery) for login and
  `sudo`. Run `enroll-auth-key` as `alexpado` without `sudo`.

On `freya-lab`, you can also [enable private SSH access](docs/guide.md#enroll-private-lab-access)
and then [set up GitOps deployments](docs/guide.md#gitops-enrollment-and-trust).
Both are disabled by default.
