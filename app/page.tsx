"use client";

import dynamic from "next/dynamic";
import { useEffect } from "react";
import { useRouter } from "next/navigation";

import { AuthScreen } from "@/components/auth/auth-screen";
import { FullScreenLoading } from "@/components/ui/loading";
import { useAuth } from "@/lib/auth/useAuth";

const SignedInHome = dynamic(() => import("@/components/home/signed-in-home"), {
	loading: () => <FullScreenLoading label="Učitavam tvoj klub…" />,
});

export default function HomePage() {
	const { isAuthenticated } = useAuth();
	const router = useRouter();

	useEffect(() => {
		if (!isAuthenticated) return;
		router.prefetch("/statistics");
		router.prefetch("/sessions");
	}, [isAuthenticated, router]);

	if (isAuthenticated === null) {
		return (
			<FullScreenLoading
				label="Vraćam tvoj klub…"
				className="bg-[rgb(3_3_4)]"
			/>
		);
	}

	if (!isAuthenticated) return <AuthScreen />;

	return <SignedInHome />;
}
