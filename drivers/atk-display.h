/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <asm/gpio.h>
#include <linux/delay.h>

static void atk_select_panel(void)
{
	static const char *const files[] = {
		"rgb0", "rgb1", "rgb2", NULL, "rgb4", "rgb5", NULL, "mipi",
	};
	ofnode node = ofnode_path("/atk-panel-id");
	struct gpio_desc pins[3];
	int count = 0, id = 0, pass, i, val;
	char filename[64];

	env_set("lcd_id", NULL);
	env_set("fdtfile", "stm32mp157d-atk.dtb");
	if (!ofnode_valid(node))
		return;
	for (i = 0; i < 3; i++) {
		if (gpio_request_by_name_nodev(node, "id-gpios", i, &pins[i], GPIOD_IS_IN))
			goto done;
		count++;
	}
	for (pass = 0; pass < 3; pass++) {
		int sample = 0;

		udelay(100);
		for (i = 0; i < 3; i++) {
			val = dm_gpio_get_value(&pins[i]);
			if (val < 0)
				goto done;
			sample |= !!val << i;
		}
		if (pass && id != sample)
			goto done;
		id = sample;
	}
	/* Factory v1.6 maps raw PJ6/PK2/PK6 value 7 to logical LCD 3. */
	if (files[id]) {
		char lcd_id[] = { '0' + (id == 7 ? 3 : id), '\0' };

		env_set("lcd_id", lcd_id);
		snprintf(filename, sizeof(filename), "stm32mp157d-atk-%s.dtb", files[id]);
		env_set("fdtfile", filename);
		printf("ATK panel straps %d lcd_id=%s: %s\n", id, lcd_id, filename);
	}
done:
	if (count)
		gpio_free_list_nodev(pins, count);
}
