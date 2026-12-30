#!/usr/bin/env bash
set -euo pipefail

# Regenerate all 43 tracked Wayland protocol modules under proto/ from pinned XML inputs.
# Usage:
#   scripts/regen-proto.sh          # regenerate tracked proto/*.blood in place
#   scripts/regen-proto.sh --check  # run two consecutive regenerations and verify byte identity with proto/

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-write}"
if [ "$MODE" != "write" ] && [ "$MODE" != "--check" ] && [ "$MODE" != "--list-specs" ] && [ "$MODE" != "--build-generator" ]; then
  echo "usage: $0 [--check | --list-specs | --build-generator PATH]" >&2
  exit 2
fi

: "${BWL_WAYLAND_XML:?BWL_WAYLAND_XML must be set (run inside nix develop)}"
: "${BWL_WAYLAND_PROTOCOLS_DIR:?BWL_WAYLAND_PROTOCOLS_DIR must be set (run inside nix develop)}"
: "${BWL_WLR_PROTOCOLS_DIR:?BWL_WLR_PROTOCOLS_DIR must be set (run inside nix develop)}"
: "${BWL_VIRTUAL_KEYBOARD_XML:?BWL_VIRTUAL_KEYBOARD_XML must be set (run inside nix develop)}"

SPECS=(
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/alpha-modifier/alpha-modifier-v1.xml|alpha_modifier_v1.blood|bwl.proto.alpha_modifier_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/color-management/color-management-v1.xml|color_management_v1.blood|bwl.proto.color_management_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/cursor-shape/cursor-shape-v1.xml|cursor_shape_v1.blood|bwl.proto.cursor_shape_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-background-effect/ext-background-effect-v1.xml|ext_background_effect_v1.blood|bwl.proto.ext_background_effect_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-data-control/ext-data-control-v1.xml|ext_data_control_v1.blood|bwl.proto.ext_data_control_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-foreign-toplevel-list/ext-foreign-toplevel-list-v1.xml|ext_foreign_toplevel_list_v1.blood|bwl.proto.ext_foreign_toplevel_list_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-idle-notify/ext-idle-notify-v1.xml|ext_idle_notify_v1.blood|bwl.proto.ext_idle_notify_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-image-capture-source/ext-image-capture-source-v1.xml|ext_image_capture_source_v1.blood|bwl.proto.ext_image_capture_source_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-image-copy-capture/ext-image-copy-capture-v1.xml|ext_image_copy_capture_v1.blood|bwl.proto.ext_image_copy_capture_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-session-lock/ext-session-lock-v1.xml|ext_session_lock_v1.blood|bwl.proto.ext_session_lock_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/ext-workspace/ext-workspace-v1.xml|ext_workspace_v1.blood|bwl.proto.ext_workspace_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/fractional-scale/fractional-scale-v1.xml|fractional_scale_v1.blood|bwl.proto.fractional_scale_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/idle-inhibit/idle-inhibit-unstable-v1.xml|idle_inhibit_v1.blood|bwl.proto.idle_inhibit_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/keyboard-shortcuts-inhibit/keyboard-shortcuts-inhibit-unstable-v1.xml|keyboard_shortcuts_inhibit_v1.blood|bwl.proto.keyboard_shortcuts_inhibit_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/stable/linux-dmabuf/linux-dmabuf-v1.xml|linux_dmabuf_v1.blood|bwl.proto.linux_dmabuf_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/linux-drm-syncobj/linux-drm-syncobj-v1.xml|linux_drm_syncobj_v1.blood|bwl.proto.linux_drm_syncobj_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/pointer-constraints/pointer-constraints-unstable-v1.xml|pointer_constraints_v1.blood|bwl.proto.pointer_constraints_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/pointer-gestures/pointer-gestures-unstable-v1.xml|pointer_gestures_v1.blood|bwl.proto.pointer_gestures_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/stable/presentation-time/presentation-time.xml|presentation_time.blood|bwl.proto.presentation_time"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/primary-selection/primary-selection-unstable-v1.xml|primary_selection_v1.blood|bwl.proto.primary_selection_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/relative-pointer/relative-pointer-unstable-v1.xml|relative_pointer_v1.blood|bwl.proto.relative_pointer_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/security-context/security-context-v1.xml|security_context_v1.blood|bwl.proto.security_context_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/single-pixel-buffer/single-pixel-buffer-v1.xml|single_pixel_buffer_v1.blood|bwl.proto.single_pixel_buffer_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/tearing-control/tearing-control-v1.xml|tearing_control_v1.blood|bwl.proto.tearing_control_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/text-input/text-input-unstable-v3.xml|text_input_v3.blood|bwl.proto.text_input_v3"
  "$BWL_WAYLAND_PROTOCOLS_DIR/stable/viewporter/viewporter.xml|viewporter.blood|bwl.proto.viewporter"
  "$BWL_VIRTUAL_KEYBOARD_XML|virtual_keyboard_v1.blood|bwl.proto.virtual_keyboard_v1"
  "$BWL_WAYLAND_XML|wayland.blood|bwl.proto.wayland"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-data-control-unstable-v1.xml|wlr_data_control_v1.blood|bwl.proto.wlr_data_control_v1"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-foreign-toplevel-management-unstable-v1.xml|wlr_foreign_toplevel_management_v1.blood|bwl.proto.wlr_foreign_toplevel_management_v1"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-layer-shell-unstable-v1.xml|wlr_layer_shell_v1.blood|bwl.proto.wlr_layer_shell_v1"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-output-management-unstable-v1.xml|wlr_output_management_v1.blood|bwl.proto.wlr_output_management_v1"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-output-power-management-unstable-v1.xml|wlr_output_power_management_v1.blood|bwl.proto.wlr_output_power_management_v1"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-screencopy-unstable-v1.xml|wlr_screencopy_v1.blood|bwl.proto.wlr_screencopy_v1"
  "$BWL_WLR_PROTOCOLS_DIR/unstable/wlr-virtual-pointer-unstable-v1.xml|wlr_virtual_pointer_v1.blood|bwl.proto.wlr_virtual_pointer_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/xdg-activation/xdg-activation-v1.xml|xdg_activation_v1.blood|bwl.proto.xdg_activation_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/xdg-decoration/xdg-decoration-unstable-v1.xml|xdg_decoration_v1.blood|bwl.proto.xdg_decoration_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/xdg-dialog/xdg-dialog-v1.xml|xdg_dialog_v1.blood|bwl.proto.xdg_dialog_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/xdg-foreign/xdg-foreign-unstable-v2.xml|xdg_foreign_v2.blood|bwl.proto.xdg_foreign_v2"
  "$BWL_WAYLAND_PROTOCOLS_DIR/unstable/xdg-output/xdg-output-unstable-v1.xml|xdg_output_v1.blood|bwl.proto.xdg_output_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/stable/xdg-shell/xdg-shell.xml|xdg_shell.blood|bwl.proto.xdg_shell"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/xdg-toplevel-drag/xdg-toplevel-drag-v1.xml|xdg_toplevel_drag_v1.blood|bwl.proto.xdg_toplevel_drag_v1"
  "$BWL_WAYLAND_PROTOCOLS_DIR/staging/xdg-toplevel-tag/xdg-toplevel-tag-v1.xml|xdg_toplevel_tag_v1.blood|bwl.proto.xdg_toplevel_tag_v1"
)

if [ "$MODE" = "--list-specs" ]; then
  printf '%s\n' "${SPECS[@]}"
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/bwl-regen.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

GEN_WS="$WORK/bwl-gen-ws"
mkdir -p "$GEN_WS"
# Stage bwl without .git/.blood and add a thin main() wrapper so bwl stays a pure library package.
(cd "$ROOT" && tar --exclude='.git' --exclude='.blood' -cf - .) | (cd "$GEN_WS" && tar -xf -)
cat > "$GEN_WS/gen_bin.blood" <<'BLOOD'
namespace bwl.gen

pub fn main() -> u8 {
    provide { std.sys.Host } { bwl.gen_main() }
}
BLOOD

GEN_BIN="$WORK/bwl-gen"
(cd "$GEN_WS" && blood build --dev bwl.gen.main -o "$GEN_BIN")

if [ "$MODE" = "--build-generator" ]; then
  cp "$GEN_BIN" "${2:?expected generator output path}"
  exit 0
fi

generate_into() {
  local dir="$1"
  mkdir -p "$dir"
  for entry in "${SPECS[@]}"; do
    IFS='|' read -r xml file ns <<<"$entry"
    "$GEN_BIN" "$xml" "$dir/$file" "$ns"
  done
}

if [ "$MODE" = "write" ]; then
  generate_into "$WORK/generated"
  # Exchange directories on one filesystem. Preserve documentation and other non-generated files.
  stage="$(mktemp -d "$ROOT/.proto-stage.XXXXXX")"
  trap 'rm -rf "$WORK" "$stage"' EXIT
  cp -a "$ROOT/proto" "$stage/proto"
  cp --remove-destination "$WORK/generated/"*.blood "$stage/proto/"
  mv --exchange --no-copy -T "$stage/proto" "$ROOT/proto"
  echo "regen-proto: wrote ${#SPECS[@]} protocol modules into proto/"
  exit 0
fi

PASS1="$WORK/pass1"
PASS2="$WORK/pass2"
generate_into "$PASS1"
generate_into "$PASS2"

diff -ru "$PASS1" "$PASS2"

# Compare every generated .blood file against tracked proto/*.blood (ignoring non-.blood docs like PROVENANCE.md)
for entry in "${SPECS[@]}"; do
  IFS='|' read -r _ file _ <<<"$entry"
  cmp -s "$PASS2/$file" "$ROOT/proto/$file" || {
    echo "regen-proto: mismatch in proto/$file" >&2
    diff -u "$ROOT/proto/$file" "$PASS2/$file" >&2 || true
    exit 1
  }
done

tracked_count="$(find "$ROOT/proto" -maxdepth 1 -name '*.blood' | wc -l)"
if [ "$tracked_count" -ne "${#SPECS[@]}" ]; then
  echo "regen-proto: expected ${#SPECS[@]} tracked proto/*.blood files, found $tracked_count" >&2
  exit 1
fi

echo "regen-proto: OK (${#SPECS[@]} modules byte-identical across 2 consecutive regenerations and tracked proto/)"
