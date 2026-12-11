<!-- vex:ai-setup -->
## Vex

This project uses Vex (`.vx` files, `vmm.toml`). Before writing or editing Vex code:

- Read the `writing-vex` skill (`.agents/skills/writing-vex/SKILL.md` or `.claude/skills/writing-vex/SKILL.md`) for Vex syntax, mutability, memory safety, and idioms. Do not assume C, C++, Rust, or Zig semantics.
- Query documentation from the terminal instead of guessing APIs:
  - `vex docs list` — list available packages (`std`, bundled packages, project dependencies), spec chapters, guides, and tutorial
  - `vex docs search <query>` — search modules, functions, types, methods, spec, and guides (`--pkg`, `--kind`)
  - `vex docs show <path>` — show full signatures, doc comments, and examples (e.g. `vex docs show std.collections.map.Map`, `vex docs show spec:generics`)
- Run `vmm check` and `vmm test` after changes and fix all errors and warnings.
<!-- /vex:ai-setup -->
