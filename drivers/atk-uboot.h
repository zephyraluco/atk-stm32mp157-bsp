/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <net.h>
#include <u-boot/sha256.h>

/* OTP MAC takes precedence. Use the SoC serial only for an unprovisioned board. */
static void atk_mac_fallback(void)
{
	const char *uid = env_get("serial#");
	u8 digest[SHA256_SUM_LEN];
	uchar mac[6];

	if (eth_env_get_enetaddr("ethaddr", mac))
		return;
	if (!uid || strlen(uid) != 24 || !strcmp(uid, "000000000000000000000000") ||
	    !strcmp(uid, "FFFFFFFFFFFFFFFFFFFFFFFF"))
		return;

	sha256_csum_wd((const unsigned char *)uid, 24, digest, 24);
	memcpy(mac, digest, sizeof(mac));
	mac[0] = (mac[0] & 0xfc) | 0x02;
	if (!eth_env_set_enetaddr("ethaddr", mac))
		printf("ATK: using local MAC %pM derived from SoC UID\n", mac);
}
