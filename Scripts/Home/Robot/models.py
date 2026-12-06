"""Rules of each supported robot style. A style is added only after its commands were seen working."""

import base64

ROOM_CLEAN = 0x37
ZONE_CLEAN = 0x10


class Smart700:
    """KaBuM! Smart 700, Tuya product pu5cpxucdrdrr21a, protocol 3.3."""

    version = 3.3
    passes = (1, 2)
    status_dp, battery_dp, fault_dp = "5", "6", "18"
    room_cleaning_status = "selectroom"
    whole_map_status = "smart_clean"
    # The status a zone cleaning reports was not recorded: any status outside these means it started.
    idle_statuses = ("charging", "charge_done", "to_charge")
    # Setting name -> data point and the accepted values, as typed -> as sent.
    on_off = {"on": True, "off": False}
    settings = {
        "suction": ("14", {"quiet": "quiet", "normal": "normal", "strong": "strong"}),
        "water": ("102", {"off": "3", "low": "0", "medium": "1", "high": "2"}),
        "y-mop": ("113", on_off),
        "dnd": ("107", on_off),
        "resume-after-charge": ("110", on_off),
        "volume": ("112", {str(level): level for level in range(0, 101)}),
    }

    def frame(self, numbers, passes):
        """Header, payload length, payload and a checksum of the payload."""
        payload = bytes([ROOM_CLEAN, passes, len(numbers), *numbers])
        return bytes([0xAA, len(payload)]) + payload + bytes([sum(payload) & 0xFF])

    def clean_command(self, numbers, passes):
        # A raw data point travels base64-encoded; hex text hangs the robot's local service.
        return "105", base64.b64encode(self.frame(numbers, passes)).decode()

    def zone_frame(self, rectangles):
        """Each rectangle is (x0, y0, x1, y1) in map units; its four corners go in the order the app sends."""
        payload = bytes([ZONE_CLEAN, len(rectangles)])
        for x0, y0, x1, y1 in rectangles:
            for x, y in ((x0, y1), (x1, y1), (x1, y0), (x0, y0)):
                payload += (x & 0xFFFF).to_bytes(2, "big") + (y & 0xFFFF).to_bytes(2, "big")
        return bytes([0xAA, len(payload)]) + payload + bytes([sum(payload) & 0xFF])

    def zone_command(self, rectangles):
        return "105", base64.b64encode(self.zone_frame(rectangles)).decode()

    def whole_map_command(self):
        return "3", "smart"

    def dock_command(self):
        return "3", "chargego"

    def pause_command(self):
        return "2", False

    def resume_command(self):
        # Turning data point 2 back on does nothing while paused.
        return "101", True

    def locate_command(self):
        return "13", True


MODELS = {"smart700": Smart700()}
