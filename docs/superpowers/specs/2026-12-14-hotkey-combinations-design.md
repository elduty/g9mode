# Per-mode hotkey combinations: design

Status: approved in chat on 2026-12-14. Ticket: G9MODE-6. Amends `2026-12-14-custom-modes-design.md`.

## Why

Every hotkey is currently ctrl+alt+cmd plus a key. On some Macs or keyboards that combination is taken by another app or awkward to press. Users need to choose the combination per mode.

## Decisions

- A mode's `key` takes either a bare key or a full combination:
  - `key = P` is ctrl+alt+cmd+P, as today, so existing configs keep working.
  - `key = shift+cmd+W` uses exactly that combination.
- The parts are separated by `+`; spaces around `+` are allowed. The last part is the key: one letter or digit, stored upper case. Every other part is a modifier: `cmd`, `ctrl`, `alt`, `option` (the same as `alt`) or `shift`, in any order and any case. A full combination needs at least one modifier, and a modifier may appear only once.
- The combination is stored in a canonical form: modifiers in the order ctrl, alt, shift, cmd, then the key. For example, `cmd+shift+w` becomes `shift+cmd+W`. This form is what `list` prints and what the duplicate check compares, so `cmd+shift+W` and `shift+cmd+W` count as the same hotkey.
- Errors name the line: an unknown modifier, a repeated modifier, no key or more than one key, a key that isn't a single letter or digit, or a combination already used by another mode.

## Output and Hammerspoon

- `g9-mode list` prints the canonical combination in the second field, for example `photo<TAB>ctrl+alt+cmd+P<TAB>…`. The field is empty for a mode without a key.
- `hammerspoon/g9-mode.lua` splits that field on `+`, takes the last part as the key and the rest as the modifiers, and binds them. A field with no `+` or an unknown modifier is a parse error: an alert, and nothing is bound.

## Tests

- The bash parser:
  - the bare-key default;
  - a full combination;
  - `option` as `alt`;
  - case and order normalisation;
  - spaces around `+`;
  - every error above;
  - duplicates across forms.
- The `list` output.
- The Lua module: binding the modifiers and key from a combination, keyless modes, and parse errors.
- README: the `key` row and an example.
