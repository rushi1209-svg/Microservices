# Contributing

- Work on a branch and open a pull request; `pr-checks.yaml` must pass.
- One logical change per commit. Prefix messages with the area, e.g. `helm:`, `argocd:`,
  `monitoring:`, `docs:`, `ci:`.
- Do not edit image tags in `helm/**/values*.yaml` by hand; the pipeline writes them.
- Never commit secrets. Use `secrets-templates/` and External Secrets instead.
- Files use LF line endings (see `.gitattributes` and `.editorconfig`).
