"""Rules of each supported robot style. A style is added only after its commands were seen working."""

import base64

ROOM_CLEAN = 0x37


class Smart700:
    """KaBuM! Smart 700, Tuya product pu5cpxucdrdrr21a, protocol 3.3."""

    version = 3.3
    passes = (1, 2)
    status_dp, battery_dp, fault_dp = "5", "6", "18"
    room_cleaning_status = "selectroom"

    def frame(self, numbers, passes):
        """Header, payload length, payload and a checksum of the payload."""
        payload = bytes([ROOM_CLEAN, passes, len(numbers), *numbers])
        return bytes([0xAA, len(payload)]) + payload + bytes([sum(payload) & 0xFF])

    def clean_command(self, numbers, passes):
        # A raw data point travels base64-encoded; hex text hangs the robot's local service.
        return "105", base64.b64encode(self.frame(numbers, passes)).decode()

    def dock_command(self):
        return "3", "chargego"

    def pause_command(self):
        return "2", False

    def resume_command(self):
        return "2", True


MODELS = {"smart700": Smart700()}
