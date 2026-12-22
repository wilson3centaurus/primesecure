import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";

// Refreshes the Supabase session cookie on every request and sends signed-out
// visitors to /login. Pages still check the user themselves (lib/auth.ts).
export async function proxy(request: NextRequest) {
  // Public, signed presentation assets contain no student data or credentials.
  // Devices verify the pinned signature before giving this content a native bridge.
  if (request.nextUrl.pathname === "/student-ui/release.json") return NextResponse.next();
  // Publisher licences and corresponding source links are public; no school data.
  if (request.nextUrl.pathname === "/school-app-notices.json") return NextResponse.next();
  // Native media search authenticates its device bearer token in the route.
  if (request.nextUrl.pathname === "/api/prime-media/search") return NextResponse.next();
  // PrimeBooks report student-set passwords with their device bearer token; the route verifies it.
  if (request.nextUrl.pathname === "/api/password-vault") return NextResponse.next();
  // PrimeParent: the public invite page (code in the #fragment, no school data) and the app's
  // API, which checks the parent's own session token in the route.
  if (request.nextUrl.pathname === "/parent" || request.nextUrl.pathname.startsWith("/api/parent/")) return NextResponse.next();
  let response = NextResponse.next({ request });

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll(cookiesToSet, headers) {
          cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
          response = NextResponse.next({ request });
          cookiesToSet.forEach(({ name, value, options }) => response.cookies.set(name, value, options));
          Object.entries(headers).forEach(([key, value]) => response.headers.set(key, value));
        },
      },
    },
  );

  const {
    data: { user },
  } = await supabase.auth.getUser();

  const isLogin = request.nextUrl.pathname === "/login";
  if (!user && !isLogin) {
    return NextResponse.redirect(new URL("/login", request.url));
  }
  if (user && isLogin) {
    return NextResponse.redirect(new URL("/devices", request.url));
  }
  return response;
}

export const config = {
  matcher: ["/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)"],
};
