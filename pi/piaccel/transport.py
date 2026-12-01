"""(Copied from EliteNext's Pi/pirender.) SpiTransport: the Pi's SPI0 (GPIO 8 CE0, 9 MISO, 10 MOSI, 11 SCLK) to the Next's Pi debug interface. Needs
dtparam=spi=on in config.txt (/dev/spidev0.0) and the spidev module (apt install python3-spidev)."""


class SpiTransport:
    """One exchange is one chip select: every byte sent, every byte that came back. Mode 0, MSB first."""

    def __init__(self, bus=0, device=0, hz=3_000_000):
        import spidev                   # (only on the Pi)
        self.spi = spidev.SpiDev()
        self.spi.open(bus, device)
        self.spi.mode = 0
        self.spi.max_speed_hz = hz

    def exchange(self, sent):
        return bytes(self.spi.xfer2(list(sent)))

    def close(self):
        self.spi.close()
