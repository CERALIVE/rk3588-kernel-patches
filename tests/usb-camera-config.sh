#!/usr/bin/env bash
# Replay the applied USB and UVC paths using a logical clock.
set -euo pipefail
t=$(mktemp -d)
trap 'rm -rf -- "$t"' EXIT
core=$1/drivers/usb/core
{
	cat <<'C'
#include <assert.h>
#define BIT(n) (1U << (n))
#include <linux/usb/quirks.h>
typedef unsigned int u32;
struct usb_device { u32 quirks; int actconfig; };
struct usb_device_id { int vendor, cls, sub, proto; u32 driver_info; };
#define USB_CLASS_VIDEO 14
#define USB_INTERFACE_INFO(c,s,p) 0,c,s,p
#define USB_VENDOR_AND_INTERFACE_INFO(v,c,s,p) v,c,s,p
enum { USB_STATE_ADDRESS, USB_STATE_CONFIGURED };
static unsigned int elapsed, waits, queries, state;
static inline void msleep(unsigned int ms)
{
	assert(state == USB_STATE_CONFIGURED);
	elapsed += ms;
	waits++;
}
#define usb_set_device_state(d,s) (state = (s))
#define usb_autosuspend_device(d) ((void)0)
#define mutex_unlock(m) ((void)0)
#define dev_info(...) ((void)0)
#define dev_err(...) ((void)0)
#define descriptors_changed(...) changed
C
	awk '/^#define USB_SET_CONFIG_DELAY[[:space:]]/' "$core/usb.h"
	awk '/^static const struct usb_device_id usb_interface_quirk_list\[/,/^};/' "$core/quirks.c"
	cat <<'C'
static u32 match(int vendor, int cls, int sub, int proto)
{
	u32 flags = 0;
	for (const struct usb_device_id *id = usb_interface_quirk_list; id->driver_info; id++)
		if ((!id->vendor || id->vendor == vendor) && id->cls == cls &&
		    id->sub == sub && id->proto == proto)
			flags |= id->driver_info;
	return flags;
}
static u32 parameter(char letter)
{
	u32 flags = 0;
	char *field = &letter;
C
	awk '/switch \(\*field\)/,/^[[:space:]]*}/' "$core/quirks.c"
	cat <<'C'
	return flags;
}
static int configure(struct usb_device *dev, int cp, int ret)
{
C
	awk '/^int usb_set_configuration\(/,/^}/ {
		if (/dev->actconfig = cp;/) emit=1
		if (/if \(cp->string/) exit
		if (emit) print
	}' "$core/message.c"
	cat <<'C'
	return 0;
}
static int reset(struct usb_device *udev, int changed, int ret)
{
C
	awk '/^static int usb_reset_and_verify_device\(.*\)$/,/^}/ {
		if (/port1 = udev->portnum;/) { emit=1; next }
		if (/if \(udev->state ==/) emit=0
		if (/ret = hub_port_init\(/) {
			print "udev->quirks = USB_QUIRK_NO_LPM;"
			print "state = USB_STATE_ADDRESS;"
		}
		if (/if \(descriptors_changed\(/) emit=1
		if (/goto done;/) { print; emit=0 }
		if (/USB_CTRL_SET_TIMEOUT\);/) { emit=1; next }
		if (/Put interfaces back/) exit
		if (emit) print
	}' "$core/hub.c"
	cat <<'C'
done:
	return 0;
re_enumerate:
	return -1;
}
static int uvc_scan_device(int status) { return status; }
static int uvc_ctrl_init_device(int status)
{
	queries++;
	return status;
}
static int probe(int dev)
{
	int ret;
C
	awk '/^static int uvc_probe\(/,/^}/ {
		if (/ret = uvc_scan_device\(dev\);/) emit=1
		if (/ret = uvc_register_chains\(dev\);/) exit
		if (emit) print
	}' "$1/drivers/media/usb/uvc/uvc_driver.c"
	cat <<'C'
error:
	return ret;
}
int main(void)
{
	u32 delay_bit = parameter('s');
	assert(delay_bit == BIT(20));
	assert(match(1, 14, 1, 0) == delay_bit);
	assert(match(1, 14, 1, 1) == delay_bit);
	assert(!match(1, 14, 2, 0) && !match(1, 14, 1, 2));
	struct usb_device audio = { match(1, 1, 1, 0), 0 };
	assert(!configure(&audio, 1, 0) && !reset(&audio, 0, 0) && !waits);

	struct usb_device cam = { match(0x046d, 14, 1, 0), 0 };
	assert(cam.quirks == (delay_bit | USB_QUIRK_RESET_RESUME));
	assert(configure(&cam, 0, -1) == -1 && !waits);
	assert(!configure(&cam, 1, 0) && waits == 1 && elapsed == 50);
	assert(probe(-1) == -1 && !queries && waits == 1);
	assert(!probe(0) && queries == 1 && waits == 1);
	assert(!probe(0) && queries == 2 && waits == 1);

	/* A driver may clear RESET_RESUME. Don't rediscover it on reset. */
	cam.quirks &= ~USB_QUIRK_RESET_RESUME;
	cam.quirks |= USB_QUIRK_NO_BOS;
	assert(!reset(&cam, 0, 0) && waits == 2 && elapsed == 100);
	assert(cam.quirks == (delay_bit | USB_QUIRK_NO_LPM));
	assert(!reset(&cam, 0, 0) && waits == 3 && elapsed == 150);
	assert(!configure(&cam, 0, 0) && !reset(&cam, 0, 0));
	assert(waits == 3 && cam.quirks == (delay_bit | USB_QUIRK_NO_LPM));
	assert(!configure(&cam, 1, 0) && waits == 4 && elapsed == 200);
	assert(reset(&cam, 0, -1) == -1 && waits == 4);
	assert(reset(&cam, 1, 0) == -1 && waits == 4);
	assert(cam.quirks == USB_QUIRK_NO_LPM);
}
C
} | cc -I"$1/include" -x c -Wall -Werror -o "$t/probe" -
"$t/probe"
