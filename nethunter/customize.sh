## [KernelSU & Magisk] [nethunter] [This is sourced, not a standalone script]
##
## Modern module-template entry point.
##
## KernelSU (and KernelSU Next) flash module zips through their own
## installer shim (ksud's installer.sh), which:
##   * sources this customize.sh with MODPATH, TMPDIR, ZIPFILE, ui_print,
##     abort, set_perm_recursive, ... already defined
##   * has already unzipped the whole module (minus META-INF/*) into $MODPATH
##
## Magisk >= 20.4 does exactly the same, so this one script serves both.
##
## The heavy lifting stays in the existing update-binary flow:
##   $ adb push *nethunter*.zip /sdcard/Download/nh.zip
##   $ adb shell 'su -c magisk --install-module /sdcard/Download/nh.zip'

SKIPUNZIP=1

## SKIPUNZIP=1 makes us responsible for unpacking the module ourselves
## (the shim skips its own unzip). META-INF/* and customize.sh are not
## module payload; the rest (module.prop, post-fs-data.sh, env.sh, tools/,
## system/, ...) is exactly what a manager expects to find in $MODPATH.
##
## kalifs-* is excluded deliberately: a bundled rootfs is ~1.9 GB, and
## tools/install-chroot.sh reads it straight out of $ZIPFILE
## (unzip -p "$ZIPFILE" "$KALIFS" | tar -xJf -). Unpacking it here as well
## would leave a dead 1.9 GB tarball in the module dir forever, and drag
## set_perm_recursive across all of it. update-magisk already unpacks
## with -x "kalifs-*" for the same reason.
unzip -o "$ZIPFILE" -x 'META-INF/*' 'customize.sh' 'kalifs-*' -d "$MODPATH" >&2 || abort "! Failed to extract module files"

## Default permissions (mirrors what the shim would have done)
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm_recursive "$MODPATH/system/bin" 0 2000 0755 0755
set_perm_recursive "$MODPATH/system/xbin" 0 2000 0755 0755

## Older entry point kept as a library: it detects BOOTMODE and dispatches to
## update-magisk (module install) or update-recovery (TWRP install).
## When we are here, a manager (Magisk or KernelSU) is by definition present,
## so BOOTMODE is forced true.
BOOTMODE=true
export BOOTMODE

echo "* Unpacking nethunter script"
unzip -o "$ZIPFILE" META-INF/com/google/android/update-binary -d "$TMPDIR" || abort "! Failed to extract"

echo "* Running nethunter script"
. "$TMPDIR/META-INF/com/google/android/update-binary"

## KernelSU Next with a metamodule (e.g. meta-overlayfs) mounts module
## content from a separate ext4 image which the metamodule's metainstall.sh
## populates from $MODPATH/system right after this script returns - and it
## never re-reads the module dir afterwards. Module post-fs-data.sh runs
## BEFORE that image is mounted at boot, so symlinks created there are
## invisible to the overlay. Generate the BusyBox applet farm here, at
## install time, so it gets baked into the image.
if [ "${KSU_INSTALL:-}" = "true" ]; then
  XBIN=$MODPATH/system/xbin
  [ -d "$XBIN" ] || XBIN=$MODPATH/system/bin
  BIN=$MODPATH/system/bin

  if [ -d "$XBIN" ]; then
    cd "$XBIN"
    ## Pick the highest busybox_nh-* version. 'ls -v' (version sort) is a GNU
    ## extension - toybox ls rejects it, so sort numerically instead.
    ## Symlinks must be RELATIVE (like post-fs-data.sh makes them): absolute
    ## targets into $MODPATH break once ksud moves modules_update -> modules.
    busybox_nh=$(ls busybox_nh-* 2>/dev/null | sort -t- -k3 -n | tail -n 1)

    if [ -n "$busybox_nh" ]; then
      echo "* Generating BusyBox applet symlinks"
      BB_RUN="$XBIN/$busybox_nh"
      ln -sf $busybox_nh busybox_nh

      ## Same collision rules as post-fs-data.sh: only shadow an applet that
      ## already exists in /system/bin when the module ships its own copy.
      sysbin="$(ls /system/bin)"
      existbin="$(ls "$BIN" 2>/dev/null || true)"
      for applet in $($BB_RUN --list); do
        case $XBIN in
          */bin)
            if [ "$(echo "$sysbin" | $BB_RUN grep "^$applet$")" ]; then
              if [ "$(echo "$existbin" | $BB_RUN grep "^$applet$")" ]; then
                $BB_RUN ln -sf busybox_nh $applet
              fi
            else
              $BB_RUN ln -sf busybox_nh $applet
            fi
            ;;
          *) $BB_RUN ln -sf busybox_nh $applet
            ;;
        esac
      done

      [ -e "$XBIN/busybox" ] || ln -s busybox_nh busybox

      chmod 755 *
      chcon u:object_r:system_file:s0 * 2>/dev/null
      cd - >/dev/null
    else
      cd - >/dev/null
    fi
  fi
fi
