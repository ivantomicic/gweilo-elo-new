import { Suspense } from "react";
import { notFound } from "next/navigation";
import { SchedulePreview } from "./schedule-preview";

export default function Page() {
	if (process.env.NODE_ENV !== "development") notFound();
	return (
		<Suspense>
			<SchedulePreview />
		</Suspense>
	);
}
