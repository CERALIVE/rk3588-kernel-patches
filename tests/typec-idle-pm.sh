#!/usr/bin/env bash
# Exercise the applied probe and role decisions, not a copy of the predicate.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -f "$tmp/check"; rmdir "$tmp"' EXIT

{
cat <<'C'
#include <assert.h>
#include <stdbool.h>
#include <string.h>
enum { USB_DR_MODE_HOST = 1, USB_DR_MODE_PERIPHERAL, USB_DR_MODE_OTG };
struct device { const char *of_node; struct device *parent; };
struct phy { struct device dev; };
struct dwc3 {
	struct device *dev;
	struct phy *usb3_generic_phy[1];
	struct { unsigned long start; } xhci_resources[1];
	int dr_mode, role_switch_default_mode;
};
#define of_device_is_compatible(n, s) ((n) && !strcmp(n, s))
#define device_property_present(d, s) of_device_is_compatible((d)->of_node, s)
static int delay, result, refs;
static bool allowed;
#define pm_runtime_set_autosuspend_delay(d, ms) (delay = (ms))
#define pm_runtime_allow(d) (allowed = true)
static int pm_runtime_get_sync(struct device *dev)
{
	assert(dev);
	refs++;
	return result;
}
#define pm_runtime_put_autosuspend(d) (--refs)
#define dev_err(...) ((void)0)
C
awk '/^static bool dwc3_rk3588_typec0\(/,/^}/' "$1"
echo 'static void probe(struct dwc3 *dwc) { (void)dwc;'
awk '/ret = dwc3_core_init_mode\(dwc\);/ { mode=1 }
     mode && /^\t}$/ { mode=0; body=1; next }
     body && /pm_runtime_put\(dev\);/ { exit }
     body { print }' "$1"
echo '}'
echo 'static bool role(struct dwc3 *dwc) { int ret = 0; bool changed = false; (void)dwc; (void)ret;'
awk '/^static void __dwc3_set_mode\(/ { worker=1 }
     worker && /pm_runtime_get_sync\(dwc->dev\)/ { body=1 }
     body && /if \(dwc->current_dr_role/ { print "changed = true; goto out;"; body=0 }
     body { print }
     worker && /^out:/ { print; getline; print; exit }' "$1"
cat <<'C'
	return changed;
}
static void check(struct dwc3 dwc, bool target)
{
	delay = 5000;
	allowed = false;
	probe(&dwc);
	assert(allowed == target);
	assert(delay == (target ? 0 : 5000));
	for (result = -1; result <= 1; result++) {
		assert(role(&dwc) == (!target || result >= 0));
		assert(refs == 0);
	}
}
int main(void)
{
	struct device controller = { .of_node = "rockchip,rk3588-dwc3" };
	struct device provider = { .of_node = "orientation-switch" };
	struct phy phy = { .dev.parent = &provider };
	struct dwc3 port = { &controller, { &phy }, {{0xfc000000}},
			     USB_DR_MODE_OTG, USB_DR_MODE_PERIPHERAL };
	check(port, true);
	struct dwc3 other = port;
	other.xhci_resources[0].start = 0xfc400000;
	check(other, false);
	other.xhci_resources[0].start = 0xfcd00000;
	check(other, false);
	other = port;
	other.dr_mode = USB_DR_MODE_HOST;
	check(other, false);
	other.dr_mode = USB_DR_MODE_PERIPHERAL;
	check(other, false);
	other = port;
	other.role_switch_default_mode = 0;
	check(other, false);
	other.role_switch_default_mode = USB_DR_MODE_HOST;
	check(other, false);
	other = port;
	other.usb3_generic_phy[0] = NULL;
	check(other, false);
	provider.of_node = NULL;
	check(port, false);
	provider.of_node = "orientation-switch";
	controller.of_node = "snps,dwc3";
	check(port, false);
}
C
} | cc -std=c11 -Wall -Wextra -Werror -x c - -o "$tmp/check"
"$tmp/check"
echo '  ok      RK3588 Type-C idle PM scope and role resume failure'
