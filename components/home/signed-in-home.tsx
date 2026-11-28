"use client";

import { AppShell } from "@/components/app-shell";
import { HomeNative } from "@/components/home/home-native";
import { t } from "@/lib/i18n";

export default function SignedInHome() {
	return (
		<AppShell
			title={t.pages.dashboard}
			showHeader={false}
			insetClassName="home-native-shell"
			bodyClassName="bg-[rgb(3_3_4)]"
			containerClassName="bg-[rgb(3_3_4)]"
			contentClassName="!gap-0 !py-0"
			contentPadding={false}
		>
			<HomeNative />
		</AppShell>
	);
}
