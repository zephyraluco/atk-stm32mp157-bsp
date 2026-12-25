"""Configure the extracted ST 2.14 BL2 for a fixed-supply STM32MP15 board."""

import re
import sys
from pathlib import Path


def configure(tree: Path) -> None:
    platform = tree / "plat/st/stm32mp1"
    header = platform / "stm32mp1_def.h"
    source = header.read_text()
    # All board supplies may be fixed. Use the ST regulator core's total
    # capacity as the upper bound, independent of the board's rail count.
    source, changes = re.subn(
        r"^#define PLAT_NB_FIXED_REGUS\s+U\(2\)$",
        "#define PLAT_NB_FIXED_REGUS PLAT_NB_RDEVS",
        source, flags=re.MULTILINE,
    )
    if changes != 1 or not re.search(r"^#define PLAT_NB_RDEVS\s+U\(19\)$", source, re.M):
        raise ValueError("Review ST regulator limits for this TF-A release")
    header.write_text(source)

    for path, statement, message in (
        (platform / "bl2_plat_setup.c", "if (fixed_regulator_register() != 0) {",
         "ATK BL2: registering supplies"),
        (platform / "bl2_plat_setup.c", "ret = stm32mp1_ddr_probe();",
         "ATK BL2: starting DDR"),
        (tree / "plat/st/common/bl2_io_storage.c",
         "stm32cubeprogrammer_usb(PHASE_SSBL, DWL_BUFFER_BASE,",
         "ATK BL2: starting USB FIP transfer"),
    ):
        text = path.read_text()
        if text.count(statement) != 1:
            raise ValueError(f"Unexpected BL2 layout in {path}")
        pos = text.index(statement)
        indent = text[text.rfind("\n", 0, pos) + 1:pos]
        trace = f'INFO("{message}\\n");\n{indent}'
        path.write_text(text[:pos] + trace + text[pos:])


if __name__ == "__main__":
    configure(Path(sys.argv[1]))
