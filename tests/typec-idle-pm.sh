#!/usr/bin/env bash
# Exercise the applied probe and role decisions, not a copy of the predicate.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -f "$tmp/check"; rmdir "$tmp"' EXIT
dir=$(dirname "$1")
function_body() {
	awk -v name="$2" '$0 ~ "^[a-z].* " name "\\(" { body=1 }
		body { print }
		body && /^}/ { exit }' "$dir/$1"
}

{
cat <<'C'
#include <assert.h>
#include <stdbool.h>
#include <string.h>
enum { USB_DR_MODE_HOST = 1, USB_DR_MODE_PERIPHERAL, USB_DR_MODE_OTG };
struct device { const char *of_node; struct device *parent; };
struct phy { struct device dev; };
typedef unsigned int u32;
enum usb_role { USB_ROLE_NONE, USB_ROLE_HOST, USB_ROLE_DEVICE };
enum { DWC3_GCTL_PRTCAP_HOST = 1, DWC3_GCTL_PRTCAP_DEVICE, DWC3_GCTL_PRTCAP_OTG };
struct work_struct { struct dwc3 *owner; bool queued, disabled; };
struct usb_role_switch { struct dwc3 *owner; };
struct dwc3 {
	struct device *dev;
	struct phy *usb3_generic_phy[1];
	struct { unsigned long start; } xhci_resources[1];
	int dr_mode, role_switch_default_mode;
	struct work_struct drd_work, vbus_draw_work;
	u32 current_dr_role, desired_dr_role, desired_otg_role;
	bool typec_device_requested, typec_device_held, typec_offline;
	int num_usb2_ports, num_usb3_ports;
	bool edev, usb2_phy, dis_split_quirk;
	bool pending_events, role_sw, gadget, otg_irq, usb_psy;
};
static bool offline, removed, released, endpoints, events, unregistered, debug_removed;
static int hardware;
static void access_core(void)
{
	assert(!offline);
	hardware++;
}
#define usb_role_switch_get_drvdata(s) ((s)->owner)
#define work_to_dwc(w) ((w)->owner)
#define queue_work(q,w) ((w)->queued = !(w)->disabled)
#define spin_lock_irqsave(l,f) ((f) = 0)
#define spin_unlock_irqrestore(l,f) ((void)(f))
#define mutex_lock(l) ((void)0)
#define mutex_unlock(l) ((void)0)
#define dwc3_pre_set_role(d,r) ((void)0)
#define DWC3_IP_IS(ip) 0
#define DWC3_VER_IS_PRIOR(ip,v) 0
#define DWC3_OTG_ROLE_IDLE 0
#define DWC3_GCTL_CORESOFTRESET 1
#define DWC3_GUCTL3_SPLITDISABLE 2
#define msleep(ms) ((void)0)
#define phy_set_mode(p,m) ((void)0)
#define otg_set_vbus(p,v) ((void)0)
#define dwc3_otg_update(d,r) assert(false)
#define dwc3_otg_exit(d) assert(false)
#define dwc3_otg_init(d) assert(false)
#define dwc3_readl(d,r) (assert(false), 0u)
#define dwc3_writel(d,r,v) do { (void)(v); assert(false); } while (0)
#define dwc3_set_prtcap(d,m,i) (access_core(), (d)->current_dr_role = (m))
#define dwc3_host_init(d) 0
#define dwc3_host_exit(d) ((void)0)
#define dwc3_core_soft_reset(d) ((void)0)
#define dwc3_event_buffers_setup(d) ((void)0)
#define dwc3_event_buffers_cleanup(d) access_core()
#define dwc3_gadget_init(d) 0
#define dwc3_enable_susphy(d,e) access_core()
#define dwc3_core_exit(d) access_core()
#define dwc3_ulpi_exit(d) ((void)0)
#define dwc3_debugfs_exit(d) (debug_removed = true)
#define dwc3_free_event_buffers(d) (events = true)
#define usb_del_gadget(g) (removed = true)
#define dwc3_gadget_free_endpoints(d) (endpoints = true)
#define usb_put_gadget(g) (released = true)
#define dma_free_coherent(...) ((void)0)
#define kfree(p) ((void)0)
#define usb_role_switch_unregister(sw) (unregistered = true)
#define extcon_unregister_notifier(...) assert(false)
#define free_irq(...) assert(false)
#define power_supply_put(p) assert(false)
#define cancel_work_sync(w) ((w)->queued = false)
#define disable_work_sync(w) ((w)->disabled = true, cancel_work_sync(w))
#define dev_set_drvdata(d,p) ((void)0)
#define pm_runtime_disable(d) ((void)0)
#define pm_runtime_dont_use_autosuspend(d) ((void)0)
static bool latched;
#define pm_runtime_suspended(d) latched
#define pm_runtime_set_suspended(d) (latched = false)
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
	if (latched)
		return -1;
	if (result < 0)
		latched = true;
	return result;
}
#define pm_runtime_put_autosuspend(d) assert(--refs >= 0)
#define pm_runtime_put_noidle(d) assert(--refs >= 0)
#define pm_runtime_get_noresume(d) (++refs)
#define dev_err(...) ((void)0)
C
awk '/^static bool dwc3_rk3588_typec0\(/,/^}/' "$1"
echo 'static void probe(struct dwc3 *dwc) { (void)dwc;'
awk '/ret = dwc3_core_init_mode\(dwc\);/ { mode=1 }
     mode && /^\t}$/ { mode=0; body=1; next }
     body && /pm_runtime_put\(dev\);/ { exit }
     body { print }' "$1"
echo '}'
function_body core.c dwc3_set_mode_attached
function_body core.c dwc3_set_mode
function_body drd.c dwc3_usb_role_switch_set
function_body gadget.c dwc3_gadget_exit
function_body drd.c dwc3_drd_exit
function_body core.c dwc3_core_exit_mode
function_body core.c dwc3_core_remove
function_body core.c __dwc3_set_mode
cat <<'C'
static void notify(struct dwc3 *dwc, enum usb_role role)
{
	struct usb_role_switch sw = { dwc };
	assert(dwc3_usb_role_switch_set(&sw, role) == 0);
	assert(dwc->drd_work.queued);
}
static void drain(struct dwc3 *dwc)
{
	dwc->drd_work.owner = dwc;
	dwc->drd_work.queued = false;
	__dwc3_set_mode(&dwc->drd_work);
}
static void recovery(struct dwc3 dwc)
{
	dwc.current_dr_role = DWC3_GCTL_PRTCAP_DEVICE;
	dwc.gadget = true;
	result = -1;
	offline = true;
	notify(&dwc, USB_ROLE_HOST);
	drain(&dwc);
	assert(!refs && dwc.current_dr_role == DWC3_GCTL_PRTCAP_DEVICE);

	/* The PHY is healthy again, but a latched PM error still rejects get_sync. */
	result = 0;
	offline = false;
	notify(&dwc, USB_ROLE_NONE);
	drain(&dwc);
	notify(&dwc, USB_ROLE_HOST);
	drain(&dwc);
	assert(!refs && dwc.current_dr_role == DWC3_GCTL_PRTCAP_HOST);
}
static void removal(struct dwc3 dwc, bool fail, bool irq, bool retry_ok)
{
	dwc.current_dr_role = DWC3_GCTL_PRTCAP_DEVICE;
	dwc.gadget = dwc.role_sw = true;
	offline = fail;
	result = fail ? -1 : 0;
	notify(&dwc, USB_ROLE_DEVICE);
	drain(&dwc);
	assert(refs == (fail ? 0 : 1));
	if (retry_ok) {
		offline = false;
		result = 0;
	}
	if (irq) {
		dwc.pending_events = true;
		refs++;
	}
	notify(&dwc, USB_ROLE_HOST);
	removed = released = endpoints = events = unregistered = debug_removed = false;
	hardware = 0;
	dwc3_core_remove(&dwc);
	assert(!refs && !dwc.pending_events && !dwc.drd_work.queued);
	assert(removed && released && endpoints && events && unregistered && debug_removed);
	assert(offline ? hardware == 0 : hardware == 4);
	offline = false;
}
static void attachment(struct dwc3 dwc)
{
	result = 0;
	dwc3_set_mode(&dwc, DWC3_GCTL_PRTCAP_DEVICE);
	drain(&dwc);
	assert(!refs);
	for (int i = 0; i < 2; i++) {
		notify(&dwc, USB_ROLE_DEVICE);
		drain(&dwc);
		assert(dwc.current_dr_role == DWC3_GCTL_PRTCAP_DEVICE && refs == 1);
		result = 1;
	}
	notify(&dwc, USB_ROLE_NONE);
	drain(&dwc);
	assert(!refs);
	notify(&dwc, USB_ROLE_DEVICE);
	notify(&dwc, USB_ROLE_NONE);
	drain(&dwc);
	assert(!refs);
	result = -1;
	notify(&dwc, USB_ROLE_DEVICE);
	drain(&dwc);
	assert(!refs);
	result = 0;
	notify(&dwc, USB_ROLE_DEVICE);
	drain(&dwc);
	assert(refs == 1);
	notify(&dwc, USB_ROLE_HOST);
	drain(&dwc);
	assert(!refs && dwc.current_dr_role == DWC3_GCTL_PRTCAP_HOST);
	notify(&dwc, USB_ROLE_DEVICE);
	drain(&dwc);
	assert(refs == 1 && dwc.current_dr_role == DWC3_GCTL_PRTCAP_DEVICE);
	notify(&dwc, USB_ROLE_NONE);
	drain(&dwc);
	assert(!refs);
}
static void check(struct dwc3 dwc, bool target)
{
	delay = 5000;
	allowed = false;
	probe(&dwc);
	assert(allowed == target);
	assert(delay == (target ? 0 : 5000));
	for (result = -1; result <= 1; result++) {
		latched = false;
		dwc.current_dr_role = DWC3_GCTL_PRTCAP_DEVICE;
		dwc.desired_dr_role = DWC3_GCTL_PRTCAP_HOST;
		drain(&dwc);
		assert(latched == (!target && result < 0));
		assert((dwc.current_dr_role == DWC3_GCTL_PRTCAP_HOST) ==
		       (!target || result >= 0));
		assert(refs == 0);
	}
}
int main(void)
{
	struct device controller = { .of_node = "rockchip,rk3588-dwc3" };
	struct device provider = { .of_node = "orientation-switch" };
	struct phy phy = { .dev.parent = &provider };
	struct dwc3 port = { .dev = &controller, .usb3_generic_phy = { &phy },
			     .xhci_resources = {{0xfc000000}}, .dr_mode = USB_DR_MODE_OTG,
			     .role_switch_default_mode = USB_DR_MODE_PERIPHERAL };
	recovery(port);
	check(port, true);
	removal(port, true, false, false);
	removal(port, true, true, false);
	removal(port, true, false, true);
	removal(port, false, false, false);
	attachment(port);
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
echo '  ok      RK3588 Type-C PM scope, peripheral attachment and failed-resume removal'
