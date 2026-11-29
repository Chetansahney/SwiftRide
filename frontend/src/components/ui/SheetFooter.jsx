// Keeps a booking sheet's main actions in view. The sheets leave room for the
// map, so on most phones their content scrolls; this footer stays pinned to
// the bottom edge until the content above it runs out.
export default function SheetFooter({ children }) {
    return (
        <div className="sticky -bottom-7 z-10 -mx-5 -mb-7 mt-1 bg-white px-5 pb-7 pt-3 shadow-[0_-12px_16px_-14px_rgba(14,15,18,0.35)]">
            {children}
        </div>
    );
}
