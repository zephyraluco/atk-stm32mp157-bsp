// SPDX-License-Identifier: GPL-2.0-only
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/iio/iio.h>
#include <linux/module.h>

#define ATK_CHAN(kind, reg) { .type = kind, .address = reg, \
	.info_mask_separate = BIT(IIO_CHAN_INFO_RAW) }

static const struct iio_chan_spec atk_channels[] = {
	ATK_CHAN(IIO_LIGHT, 0x0c),
	ATK_CHAN(IIO_PROXIMITY, 0x0e),
	{ .type = IIO_INTENSITY, .modified = 1, .channel2 = IIO_MOD_LIGHT_IR,
	  .address = 0x0a, .info_mask_separate = BIT(IIO_CHAN_INFO_RAW) },
};

struct atk_sensor {
	struct i2c_client *client;
	struct mutex lock;
};

static int atk_read(struct iio_dev *dev, const struct iio_chan_spec *chan,
		    int *val, int *val2, long mask)
{
	struct atk_sensor *sensor = iio_priv(dev);
	int lo, hi;

	if (mask != IIO_CHAN_INFO_RAW)
		return -EINVAL;

	guard(mutex)(&sensor->lock);
	lo = i2c_smbus_read_byte_data(sensor->client, chan->address);
	if (lo < 0)
		return lo;
	hi = i2c_smbus_read_byte_data(sensor->client, chan->address + 1);
	if (hi < 0)
		return hi;
	if (chan->type != IIO_LIGHT && (lo & BIT(7)))
		return -ERANGE;
	if (chan->type == IIO_LIGHT)
		*val = (hi << 8) | lo;
	else if (chan->type == IIO_PROXIMITY)
		*val = ((hi & 0x3f) << 4) | (lo & 15);
	else
		*val = (hi << 2) | (lo & 3);
	return IIO_VAL_INT;
}

static const struct iio_info atk_info = { .read_raw = atk_read };

static void atk_powerdown(void *client)
{
	i2c_smbus_write_byte_data(client, 0, 0);
}

static int atk_probe(struct i2c_client *client)
{
	struct iio_dev *dev;
	struct atk_sensor *sensor;
	int ret;

	if (!i2c_check_functionality(client->adapter, I2C_FUNC_SMBUS_BYTE_DATA))
		return -EOPNOTSUPP;
	dev = devm_iio_device_alloc(&client->dev, sizeof(*sensor));
	if (!dev)
		return -ENOMEM;
	sensor = iio_priv(dev);
	sensor->client = client;
	mutex_init(&sensor->lock);
	ret = i2c_smbus_write_byte_data(client, 0, 4);
	if (ret < 0)
		return ret;
	msleep(50);
	ret = i2c_smbus_write_byte_data(client, 0, 3);
	if (ret < 0)
		return ret;
	ret = devm_add_action_or_reset(&client->dev, atk_powerdown, client);
	if (ret)
		return ret;
	msleep(120);
	dev->name = "ap3216c";
	dev->info = &atk_info;
	dev->modes = INDIO_DIRECT_MODE;
	dev->channels = atk_channels;
	dev->num_channels = ARRAY_SIZE(atk_channels);
	return devm_iio_device_register(&client->dev, dev);
}

static const struct of_device_id atk_ids[] = {
	{ .compatible = "liteon,ap3216c" }, {}
};
MODULE_DEVICE_TABLE(of, atk_ids);

static struct i2c_driver atk_driver = {
	.driver = { .name = "atk-ap3216c", .of_match_table = atk_ids },
	.probe = atk_probe,
};
module_i2c_driver(atk_driver);
MODULE_LICENSE("GPL");
