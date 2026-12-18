#!/usr/bin/env bash
# Compare the pinned and applied IRQ workers on the same synthetic FIFO.
set -euo pipefail
src=$1
tag=$2
t=$(mktemp -d)
trap 'rm -rf -- "$t"' EXIT
git show "$tag:$src/fusb302.c" |
	awk '/^static int fusb302_pd_read_message\(/ {copy=1}
	     /^static irqreturn_t fusb302_irq_intn/ {copy=0}
	     /^static void fusb302_irq_work\(.*\)$/ {copy=1}
	     /^static int init_gpio/ {copy=0}
	     copy {print}' > "$t/original.inc"
awk '
/^#define FUSB302_RX_MSG_MAX/ {copy=1}
/^struct fusb302_chip \{/ {copy=0}
/^static void fusb302_pd_rx_reset\(/ {copy=1}
/^static int fusb302_pd_set_auto_goodcrc/ {copy=0}
/^static int fusb302_pd_rx_start\(.*;$/ {print}
/^static int tcpm_set_pd_rx\(/,/^}/ {print}
/^static void fusb302_pd_rx_drop/ {copy=1}
/^static irqreturn_t fusb302_irq_intn/ {copy=0}
/^static void fusb302_irq_work\(.*\)$/ {copy=1}
/^static int init_gpio/ {copy=0}
/INIT_DELAYED_WORK\(&chip->rx_recheck,/ {
	print "static void init_rx(struct fusb302_chip *chip) {"
	print
	print "}"
}
/^static void fusb302_remove\(/,/^}/ {print}
/^static int fusb302_pm_(suspend|resume)\(/,/^}/ {print}
copy {print}' "$src/fusb302.c" > "$t/rx.inc"
cc -std=gnu11 -O1 -Wall -Werror -fsanitize=undefined,bounds -fno-sanitize-recover=all \
	-I"$src" -I"$t" "$(dirname "$0")/fusb302-rx.c" -o "$t/replay"
"$t/replay"
