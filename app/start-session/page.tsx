"use client";

import { useEffect } from "react";
import { useRouter } from "next/navigation";
import { PageLoading } from "@/components/ui/loading";

export default function StartSessionPage() {
	const router = useRouter();
	useEffect(() => {
		sessionStorage.removeItem("selectedPlayers");
		router.replace("/start-session/players");
	}, [router]);
	return <PageLoading label="Učitavam igrače…" />;
}
