// SPDX-License-Identifier: GPL-2.0
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include <linux/mtd/mtd.h>
#include <linux/mtd/partitions.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/slab.h>
#include <linux/spi/spi.h>
#include <linux/string.h>

static int step = 3;
module_param(step, int, 0444);
MODULE_PARM_DESC(step, "0=probe-only, 1=create-spifc, 2=attach-spinand, 3=add-mtd-parts");

static struct platform_device *spifc_pdev;
static struct spi_device *spinand_dev;

static int match_spi_ctlr(struct device *dev, void *data)
{
	const char *name = dev_name(dev);

	if (name && strncmp(name, "spi", 3) == 0) {
		*(struct spi_controller **)data =
			container_of(dev, struct spi_controller, dev);
		return 1;
	}
	return 0;
}

static int __init hx5_spifc_wake_init(void)
{
	struct device_node *np;
	struct property *prop;
	struct spi_controller *ctlr = NULL;
	struct spi_board_info bi = {
		.modalias = "spi-nand",
		.max_speed_hz = 50000000,
		.chip_select = 0,
		.mode = 0,
	};
	struct mtd_info *mtd;
	char *okay_buf;
	__be32 *freq_buf;
	__be32 freq_val = cpu_to_be32(50000000);
	int ret;

	pr_info("hx5_spifc_wake: init start (step=%d)\n", step);

	np = of_find_node_by_path("/soc/spi@10d0f000");
	if (!np) {
		pr_err("hx5_spifc_wake: /soc/spi@10d0f000 not found in DT\n");
		return -ENODEV;
	}

	prop = of_find_property(np, "status", NULL);
	pr_info("hx5_spifc_wake: found spi@10d0f000, status=%s\n",
		(prop && prop->value) ? (const char *)prop->value : "(none)");

	if (step == 0) {
		of_node_put(np);
		return 0;
	}

	/*
	 * Do NOT write into prop->value directly: FDT memory on arm64 can be
	 * mapped read-only. Allocate writable heap buffers and swap pointers.
	 */
	if (prop) {
		okay_buf = kstrdup("okay", GFP_KERNEL);
		if (!okay_buf) {
			of_node_put(np);
			return -ENOMEM;
		}
		prop->value = okay_buf;
		prop->length = 5;
	}

	prop = of_find_property(np, "spi-max-frequency", NULL);
	if (prop) {
		freq_buf = kmemdup(&freq_val, sizeof(freq_val), GFP_KERNEL);
		if (!freq_buf) {
			of_node_put(np);
			return -ENOMEM;
		}
		prop->value = freq_buf;
		prop->length = sizeof(freq_val);
	}

	of_node_clear_flag(np, OF_POPULATED);

	spifc_pdev = of_find_device_by_node(np);
	if (!spifc_pdev)
		spifc_pdev = of_platform_device_create(np, NULL, NULL);
	of_node_put(np);

	if (!spifc_pdev) {
		pr_err("hx5_spifc_wake: failed to create platform device for spi@10d0f000\n");
		return -ENODEV;
	}
	pr_info("hx5_spifc_wake: platform device ready: %s\n", dev_name(&spifc_pdev->dev));

	if (step == 1)
		return 0;

	device_for_each_child(&spifc_pdev->dev, &ctlr, match_spi_ctlr);
	if (!ctlr) {
		pr_err("hx5_spifc_wake: zx279133-sfc did not register spi controller\n");
		return -EAGAIN;
	}
	pr_info("hx5_spifc_wake: found spi controller: %s\n", dev_name(&ctlr->dev));

	spinand_dev = spi_new_device(ctlr, &bi);
	if (!spinand_dev) {
		pr_err("hx5_spifc_wake: spi_new_device(spi-nand) failed\n");
		return -ENODEV;
	}
	pr_info("hx5_spifc_wake: spi-nand device registered\n");

	if (step == 2)
		return 0;

	mtd = get_mtd_device(NULL, 0);
	if (IS_ERR(mtd)) {
		pr_warn("hx5_spifc_wake: spi-nand attached, but mtd0 not ready (%ld)\n",
			PTR_ERR(mtd));
		return 0;
	}

	/*
	 * Expose OEM kernel0 (0x00200000, 32M) and kernel1 (0x02200000, 32M)
	 * as explicit partitions so boot (0x00000000) is never touched.
	 */
	ret = mtd_add_partition(mtd, "hx5_kernel0", 0x00200000, 0x02000000);
	if (ret)
		pr_warn("hx5_spifc_wake: mtd_add_partition(hx5_kernel0) = %d\n", ret);

	ret = mtd_add_partition(mtd, "hx5_kernel1", 0x02200000, 0x02000000);
	if (ret)
		pr_warn("hx5_spifc_wake: mtd_add_partition(hx5_kernel1) = %d\n", ret);

	put_mtd_device(mtd);
	pr_info("hx5_spifc_wake: SPI-NAND awakened successfully! Check /proc/mtd\n");
	return 0;
}

static void __exit hx5_spifc_wake_exit(void)
{
	pr_info("hx5_spifc_wake: unloading\n");
}

module_init(hx5_spifc_wake_init);
module_exit(hx5_spifc_wake_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("HX5-9saLite Rescue");
MODULE_DESCRIPTION("Wake up ZX279133 SPIFC SPI-NAND on Dec-7 transition kernel");
