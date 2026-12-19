// SPDX-License-Identifier: GPL-2.0-only
/* Copyright (C) 2026 Intel Corporation */

#include <linux/array_size.h>
#include <linux/bitfield.h>
#include <linux/bits.h>
#include <linux/dev_printk.h>
#include <linux/dmi.h>
#include <linux/errno.h>
#include <linux/io.h>
#include <linux/moduleparam.h>
#include <linux/types.h>

#include "ipu6.h"
#include "ipu6-bus.h"
#include "ipu6-isys.h"
#include "ipu6-platform-buttress-regs.h"
#include "ipu4p-isys-csi2-regs.h"

struct ipu4p_phy_bb_config {
	u8 bb;
	u8 crc;
	u8 drc;
	u8 afe;
};

#define IPU4P_CSI2_GPREG_CR_PORT_CONFIG_DEFAULT	0x3895
#define IPU4P_CSI_BSCAN_EXCLUDE			(BIT(9) | BIT(18) | BIT(27))

struct ipu4p_csi2_timing_quirk {
	unsigned int port;
	unsigned int nlanes;
	u32 data_ticks;
};

/* The Surface Pro 7 front camera needs shifted CSI-2 data timing on IPU4P. */
static const struct ipu4p_csi2_timing_quirk ipu4p_surface_pro7_timing = {
	.port = 2,
	.nlanes = 2,
	/*
	 * Reverse-engineered from a Windows camera driver:
	 *     data_ticks = 1360 - 32000 / F_MHz
	 * At 350 MHz, integer division gives 1269.
	 */
	.data_ticks = 1269,
};

/*
 * IR experiment: the IPU4P combo ports (index >= 1) seem to use a register
 * layout shifted by one word relative to IPU6, so the generic timing writes
 * land in the wrong registers (e.g. csettle ends up in the clock-lane TERMEN).
 *   combo_mode 0: original behaviour
 *   combo_mode 1: shifted layout, write combo_data_ticks to the data lanes
 *   combo_mode 2: leave all timing registers at their reset values
 */
static int combo_mode = 1;
module_param(combo_mode, int, 0644);
MODULE_PARM_DESC(combo_mode, "IPU4P combo-port CSI-2 timing: 0=generic, 1=shifted data ticks, 2=reset values");
static uint combo_data_ticks = 1227;
module_param(combo_data_ticks, uint, 0644);
MODULE_PARM_DESC(combo_data_ticks, "data ticks for combo ports in combo_mode 1 (1360 - 32000/F_MHz)");

/* PHY building block 8 feeds the OV7251 port (source 6); values from D-PHY Table B */
static bool bb8_init = true;
module_param(bb8_init, bool, 0444);
MODULE_PARM_DESC(bb8_init, "Configure PHY building block 8 (IR camera port)");
static uint bb8_afe = 0x44104015;
module_param(bb8_afe, uint, 0444);
MODULE_PARM_DESC(bb8_afe, "Raw AFE_CONFIG value for BB8");

static const struct dmi_system_id ipu4p_csi2_timing_quirks[] = {
	{
		.ident = "Microsoft Surface Pro 7",
		.matches = {
			DMI_EXACT_MATCH(DMI_SYS_VENDOR, "Microsoft Corporation"),
			DMI_EXACT_MATCH(DMI_PRODUCT_NAME, "Surface Pro 7"),
		},
		.driver_data = (void *)&ipu4p_surface_pro7_timing,
	},
	{}
};

static const struct ipu4p_phy_bb_config ipu4p_phy_bb_configs[] = {
	{ 4, 13, 32, 0x0f },
	{ 6, 13, 32, 0x15 },
	{ 10, 13, 32, 0x15 },
	{ 12, 13, 32, 0x0f },
	{ 14, 13, 32, 0x15 },
};

static void ipu4p_isys_configure_phy_bb(struct ipu6_device *isp,
					const struct ipu4p_phy_bb_config *config)
{
	void __iomem *base = isp->base;
	u32 value;

	value = readl(base + IPU4P_BUTTRESS_REG_CPHYX_DLL_OVRD(config->bb));
	value &= ~GENMASK(6, 1);
	value |= FIELD_PREP(GENMASK(6, 1), config->crc) | BIT(0);
	writel(value, base + IPU4P_BUTTRESS_REG_CPHYX_DLL_OVRD(config->bb));

	value = readl(base + IPU4P_BUTTRESS_REG_DPHYX_DLL_OVRD(config->bb));
	value &= ~GENMASK(6, 1);
	value |= FIELD_PREP(GENMASK(6, 1), config->drc) | BIT(0);
	writel(value, base + IPU4P_BUTTRESS_REG_DPHYX_DLL_OVRD(config->bb));

	value = config->afe | FIELD_PREP(GENMASK(30, 29), 2);
	writel(value, base + IPU4P_BUTTRESS_REG_BBX_AFE_CONFIG(config->bb));
}

void ipu4p_isys_phy_setup(struct ipu6_isys *isys)
{
	struct ipu6_device *isp = isys->adev->isp;
	void __iomem *isys_base = isys->pdata->base;

	writel(IPU4P_CSI2_GPREG_CR_PORT_CONFIG_DEFAULT,
	       isys_base + IPU4P_ISYS_GPOFFSET +
	       IPU4P_CSI2_GPREG_CR_PORT_CONFIG);
	writel(IPU4P_CSI2_GPREG_CR_PORT_CONFIG_DEFAULT,
	       isys_base + IPU4P_ISYS_COMBO_GPOFFSET +
	       IPU4P_CSI2_GPREG_CR_PORT_CONFIG);
	writel(IPU4P_CSI_BSCAN_EXCLUDE,
	       isp->base + IPU4P_BUTTRESS_REG_CSI_BSCAN_EXCLUDE);

	for (unsigned int i = 0; i < ARRAY_SIZE(ipu4p_phy_bb_configs); i++)
		ipu4p_isys_configure_phy_bb(isp, &ipu4p_phy_bb_configs[i]);

	if (bb8_init) {
		static const struct ipu4p_phy_bb_config bb8 = { 8, 13, 32, 0 };
		void __iomem *base = isp->base;

		ipu4p_isys_configure_phy_bb(isp, &bb8);
		writel(bb8_afe, base + IPU4P_BUTTRESS_REG_BBX_AFE_CONFIG(8));
		dev_info(&isys->adev->auxdev.dev,
			 "IR-EXP BB8: cphy 0x%x dphy 0x%x afe 0x%x\n",
			 readl(base + IPU4P_BUTTRESS_REG_CPHYX_DLL_OVRD(8)),
			 readl(base + IPU4P_BUTTRESS_REG_DPHYX_DLL_OVRD(8)),
			 readl(base + IPU4P_BUTTRESS_REG_BBX_AFE_CONFIG(8)));
	}
}

static void ipu4p_isys_csi_irq_enable(struct ipu6_isys *isys,
				      unsigned int port)
{
	void __iomem *base = isys->pdata->base;
	u32 offset = ipu4p_isys_csi_irq_ctrl_base(port);
	u32 offset0 = ipu4p_isys_csi_irq_ctrl0_base(port);
	u32 mask = IPU4P_ISYS_CSI_ERROR_MASK;

	writel(IPU4P_ISYS_CSI_IRQ_ACTIVE,
	       base + offset);
	writel(0, base + offset + IPU4P_ISYS_IRQ_LEVEL_NOT_PULSE_OFFSET);
	writel(0xffffffff, base + offset + IPU4P_ISYS_IRQ_CLEAR_OFFSET);
	writel(IPU4P_ISYS_CSI_IRQ_ACTIVE,
	       base + offset + IPU4P_ISYS_IRQ_MASK_OFFSET);
	writel(IPU4P_ISYS_CSI_IRQ_ACTIVE,
	       base + offset + IPU4P_ISYS_IRQ_ENABLE_OFFSET);

	writel(mask, base + offset0);
	writel(0, base + offset0 + IPU4P_ISYS_IRQ_LEVEL_NOT_PULSE_OFFSET);
	writel(0xffffffff, base + offset0 + IPU4P_ISYS_IRQ_CLEAR_OFFSET);
	writel(mask, base + offset0 + IPU4P_ISYS_IRQ_MASK_OFFSET);
	writel(mask, base + offset0 + IPU4P_ISYS_IRQ_ENABLE_OFFSET);
}

static void ipu4p_isys_csi_irq_disable(struct ipu6_isys *isys,
				       unsigned int port)
{
	void __iomem *base = isys->pdata->base;
	u32 offset = ipu4p_isys_csi_irq_ctrl_base(port);
	u32 offset0 = ipu4p_isys_csi_irq_ctrl0_base(port);

	writel(0, base + offset + IPU4P_ISYS_IRQ_MASK_OFFSET);
	writel(0, base + offset + IPU4P_ISYS_IRQ_ENABLE_OFFSET);
	writel(0xffffffff, base + offset + IPU4P_ISYS_IRQ_CLEAR_OFFSET);

	writel(0, base + offset0 + IPU4P_ISYS_IRQ_MASK_OFFSET);
	writel(0, base + offset0 + IPU4P_ISYS_IRQ_ENABLE_OFFSET);
	writel(0xffffffff, base + offset0 + IPU4P_ISYS_IRQ_CLEAR_OFFSET);
}

/* PHY settings persist until ISYS is power-cycled. */
int ipu4p_isys_phy_set_power(struct ipu6_isys *isys,
			     struct ipu6_isys_csi2_config *cfg,
			     const struct ipu6_isys_csi2_timing *timing,
			     bool on)
{
	struct ipu6_isys_csi2 *csi2;
	const struct dmi_system_id *dmi_id;
	const struct ipu4p_csi2_timing_quirk *quirk;
	void __iomem *base;
	u32 value;

	if (!cfg || cfg->port >= isys->pdata->ipdata->csi2.nports)
		return -EINVAL;

	csi2 = &isys->csi2[cfg->port];
	base = csi2->base;

	if (!on) {
		value = readl(base + IPU4P_CSI2_RX_CONFIG);
		value &= ~(IPU4P_CSI2_RX_CONFIG_DISABLE_BYTE_CLK_GATING |
			   IPU4P_CSI2_RX_CONFIG_RELEASE_LP11);
		writel(value, base + IPU4P_CSI2_RX_CONFIG);
		writel(0, base + IPU4P_CSI2_RX_ENABLE);

		ipu4p_isys_csi_irq_disable(isys, cfg->port);

		return 0;
	}

	if (cfg->nlanes != 1 && cfg->nlanes != 2 && cfg->nlanes != 4)
		return -EINVAL;

	if (csi2->phy_mode != PHY_MODE_DPHY)
		return -EOPNOTSUPP;

	if (!timing)
		return -EINVAL;

	dmi_id = dmi_first_match(ipu4p_csi2_timing_quirks);
	quirk = dmi_id ? dmi_id->driver_data : NULL;

	dev_info(&isys->adev->auxdev.dev,
		 "IR-EXP port %u lanes %u combo_mode %d regs 0x2c..0x50: %x %x %x %x %x %x %x %x %x %x\n",
		 cfg->port, cfg->nlanes, combo_mode,
		 readl(base + 0x2c), readl(base + 0x30), readl(base + 0x34),
		 readl(base + 0x38), readl(base + 0x3c), readl(base + 0x40),
		 readl(base + 0x44), readl(base + 0x48), readl(base + 0x4c),
		 readl(base + 0x50));

	if (cfg->port != 0 && combo_mode != 0 &&
	    !(quirk && cfg->port == quirk->port && cfg->nlanes == quirk->nlanes)) {
		if (combo_mode == 1)
			for (unsigned int lane = 0; lane < cfg->nlanes; lane++)
				writel(combo_data_ticks, base +
				       IPU4P_CSI2_RX_DLY_CNT_SHIFTED_DATA_TICKS(lane));
		dev_info(&isys->adev->auxdev.dev,
			 "IR-EXP port %u: combo timing mode %d, data ticks %u\n",
			 cfg->port, combo_mode, combo_data_ticks);
	} else if (quirk && cfg->port == quirk->port &&
	    cfg->nlanes == quirk->nlanes) {
		for (unsigned int lane = 0; lane < cfg->nlanes; lane++)
			writel(quirk->data_ticks,
			       base +
			       IPU4P_CSI2_RX_DLY_CNT_SHIFTED_DATA_TICKS(lane));

		dev_dbg(&isys->adev->auxdev.dev,
			"using Surface Pro 7 shifted timing for CSI-2 port %u, %u lanes\n",
			cfg->port, cfg->nlanes);
	} else {
		writel(timing->ctermen,
		       base + IPU4P_CSI2_RX_DLY_CNT_TERMEN_CLANE);
		writel(timing->csettle,
		       base + IPU4P_CSI2_RX_DLY_CNT_SETTLE_CLANE);

		for (unsigned int lane = 0; lane < cfg->nlanes; lane++) {
			writel(timing->dtermen,
			       base + IPU4P_CSI2_RX_DLY_CNT_TERMEN_DLANE(lane));
			writel(timing->dsettle,
			       base + IPU4P_CSI2_RX_DLY_CNT_SETTLE_DLANE(lane));
		}
	}

	value = readl(base + IPU4P_CSI2_RX_CONFIG);
	value |= IPU4P_CSI2_RX_CONFIG_DISABLE_BYTE_CLK_GATING |
		 IPU4P_CSI2_RX_CONFIG_RELEASE_LP11;
	writel(value, base + IPU4P_CSI2_RX_CONFIG);

	writel(cfg->nlanes, base + IPU4P_CSI2_RX_NOF_ENABLED_LANES);
	writel(0, base + IPU4P_CSI2_RX_ENABLE);

	ipu4p_isys_csi_irq_enable(isys, cfg->port);

	writel(IPU4P_CSI2_RX_ENABLE_ENABLE,
	       base + IPU4P_CSI2_RX_ENABLE);

	return 0;
}
