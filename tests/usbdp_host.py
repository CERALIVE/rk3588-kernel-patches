"""Run the applied v7.2 host and PHY callbacks with simulated hardware."""

from pathlib import Path
import subprocess
import tempfile


def function(source: str, signature: str) -> str:
    start = source.index(signature)
    return source[start:source.index("\n}", start) + 2] + "\n"


def main() -> None:
    phy = Path("drivers/phy/rockchip/phy-rockchip-usbdp.c").read_text()
    core = Path("drivers/usb/dwc3/core.c").read_text()
    generic = Path("drivers/phy/phy-core.c").read_text()
    role = function(core, "static void __dwc3_set_mode(")
    if not (role.index("dwc3_gadget_exit(dwc)") <
            role.index("dwc3_rk3588_prepare_host(dwc)") <
            role.index("dwc3_host_init(dwc)")):
        raise ValueError("PIPE reset must be outside the live role")
    ops = phy.split("static const struct phy_ops rk_udphy_usb3_phy_ops = {")[1].split("};")[0]
    if ".reset" not in ops or "rk_udphy_usb3_reset" not in ops:
        raise ValueError("USB3 reset not connected")

    harness = Path(__file__).with_suffix(".c.in").read_text()
    callbacks = "".join(function(phy, "static " + signature + "(") for signature in (
        "int rk_udphy_u3_port_disable", "int rk_udphy_dplane_get",
        "void rk_udphy_dplane_enable", "void rk_udphy_set_typec_default_mapping",
        "int rk_udphy_orien_sw_set", "int rk_udphy_status_check",
        "int rk_udphy_init", "int rk_udphy_setup", "void rk_udphy_disable",
        "int rk_udphy_power_on", "void rk_udphy_power_off",
        "int rk_udphy_dp_phy_power_on", "int rk_udphy_dp_phy_power_off",
        "int rk_udphy_dp_phy_verify_link_rate", "int rk_udphy_dp_phy_verify_lanes",
        "int rk_udphy_dp_phy_verify_voltages", "void rk_udphy_dp_set_voltage",
        "int rk_udphy_dp_phy_configure",
        "int rk_udphy_usb3_phy_init", "int rk_udphy_usb3_phy_exit",
        "int rk_udphy_usb3_reset",
    ))
    callbacks += "static const struct phy_ops rk_udphy_usb3_phy_ops = {" + ops + "};\n"
    callbacks += function(generic, "int phy_reset(")
    callbacks += function(core, "static void dwc3_rk3588_prepare_host(") + role
    with tempfile.TemporaryDirectory() as directory:
        binary = Path(directory) / "host"
        subprocess.run(
            ["cc", "-std=gnu11", "-Wall", "-Werror", "-x", "c", "-", "-o", binary],
            input=harness.replace("/* CALLBACKS */", callbacks), text=True, check=True,
        )
        subprocess.run([binary], check=True)


if __name__ == "__main__":
    main()
