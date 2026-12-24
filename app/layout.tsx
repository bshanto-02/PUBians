import "./globals.css";
export const metadata = { title: "PUBians", description: "Study materials for Pundra University students" };
export default function Layout({ children }: { children: React.ReactNode }) {
  return <html lang="en"><body>{children}</body></html>;
}
