#!/usr/bin/env bash
# Exercise the applied probe path with a logical clock, not a real USB device.
set -euo pipefail
t=$(mktemp -d)
trap 'rm -rf -- "$t"' EXIT
{
	cat <<'C'
#include <assert.h>
static unsigned int elapsed, waits, queries;
static inline void msleep(unsigned int ms) { elapsed += ms; waits++; }
static int uvc_scan_device(int status) { return status; }
static int uvc_ctrl_init_device(int status)
{
	queries++;
	assert(elapsed == 100 * queries && waits == queries);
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
	}' "$1"
	cat <<'C'
error:
	return ret;
}
int main(void)
{
	assert(probe(-1) == -1 && waits == 0);
	assert(probe(0) == 0 && queries == 1 && waits == 1);
	assert(probe(0) == 0 && queries == 2 && waits == 2);
}
C
} | cc -x c -Wall -Werror -o "$t/probe" -
"$t/probe"
