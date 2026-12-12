"""Offline regression checks for the gateway's fail-closed rule ordering.

These checks do not replace `nft -c -f` on Linux or packet-level VM acceptance.
"""

from pathlib import Path
import re
import unittest


CONFIG = Path(__file__).resolve().parents[1] / "config" / "nftables-gateway.example.conf"
TEXT = "\n".join(line.split("#", 1)[0].strip() for line in CONFIG.read_text().splitlines())


def chain(name):
    match = re.search(r"\bchain " + re.escape(name) + r"\s*\{", TEXT)
    if match is None:
        raise AssertionError(f"Missing chain: {name}")
    start = match.end()
    depth = 1
    for end in range(start, len(TEXT)):
        depth += (TEXT[end] == "{") - (TEXT[end] == "}")
        if depth == 0:
            return [line.strip() for line in TEXT[start:end].splitlines() if line.strip()]
    raise AssertionError(f"Unclosed chain: {name}")


class GatewayOrdering(unittest.TestCase):
    def test_only_owned_tables_are_flushed(self):
        self.assertNotRegex(TEXT, r"\bflush\s+ruleset\b")
        self.assertEqual(
            re.findall(r"^flush table (.+)$", TEXT, re.M),
            ["inet failclosed_gateway", "ip nat_gateway"],
        )
        for table in ("inet failclosed_gateway", "ip nat_gateway"):
            self.assertLess(TEXT.index("add table " + table), TEXT.index("flush table " + table))

    def test_discover_and_wan_dhcp_replies_have_no_source_subnet_requirement(self):
        rules = chain("input")
        self.assertIn("iifname $LAN_IF udp sport 68 udp dport 67 accept", rules)
        self.assertIn("iifname $WAN_IF udp sport 67 udp dport 68 accept", rules)

    def test_wan_drop_precedes_tun_and_connection_tracking(self):
        rules = chain("output")
        self.assertIn("policy drop;", rules[0])
        self.assertEqual(rules[1], "meta nfproto ipv6 drop")
        drop = rules.index("oifname $WAN_IF counter drop")
        self.assertEqual(
            rules[drop - 1], "oifname $WAN_IF ip daddr $VPS_IP tcp dport $VPS_PORT accept"
        )
        self.assertLess(drop, rules.index("oifname $TUN_IF accept"))
        for i, rule in enumerate(rules):
            if "ct state" in rule:
                self.assertGreater(i, drop)
                self.assertTrue(rule.startswith("oifname != $WAN_IF "))

    def test_forward_has_early_drop_quic_rejection_and_bidirectional_mss(self):
        rules = chain("forward")
        self.assertIn("policy drop;", rules[0])
        self.assertEqual(rules[1], "meta nfproto ipv6 drop")
        quic = rules.index(
            "iifname $LAN_IF ip saddr $LAN_CIDR udp dport 443 reject with icmp type port-unreachable"
        )
        drop = rules.index("iifname $LAN_IF oifname $WAN_IF counter drop")
        for i, rule in enumerate(rules):
            if "ct state" in rule:
                self.assertGreater(i, drop)
                self.assertGreater(i, quic)
        for interfaces in ("iifname $LAN_IF oifname $TUN_IF", "iifname $TUN_IF oifname $LAN_IF"):
            mss = [i for i, rule in enumerate(rules) if rule.startswith(interfaces) and "maxseg size set rt mtu" in rule]
            accept = [i for i, rule in enumerate(rules) if rule.startswith(interfaces) and rule.endswith("accept")]
            self.assertEqual(len(mss), 1)
            self.assertTrue(accept and mss[0] < min(accept))


if __name__ == "__main__":
    unittest.main()
