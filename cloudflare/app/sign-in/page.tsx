import { safeReturnPath } from "@/features/auth/paths";
import { SignInForm } from "@/features/auth/sign-in-form";
import { OAuthControls } from "@/features/auth/oauth-controls";
import { isSpotterApp, oauthNotice } from "@/features/auth/oauth-ui";
import { getChatGPTUser } from "@/app/chatgpt-auth";
import { headers } from "next/headers";
import { redirect } from "next/navigation";

export const dynamic = "force-dynamic";

export default async function SignIn({ searchParams }: { searchParams: Promise<{ return_to?: string | string[]; auth?: string; account_deleted?: string }> }) {
  const { return_to, auth, account_deleted } = await searchParams;
  // Absent after an unfinished Apple or Google sign-in. The tab still remembers the destination then.
  const returnTo = return_to === undefined ? undefined : safeReturnPath(return_to);
  // Someone who is signed in already, for example through the Back button, has nothing to do here.
  if (!account_deleted && await getChatGPTUser()) redirect(returnTo ?? "/");
  const app = isSpotterApp((await headers()).get("user-agent") ?? "");
  return <div className="app"><main className="content content-today">
    <section className="card padded feature-stack">
      <h1>登录训练搭子</h1>
      {(account_deleted === "done" || account_deleted === "apple") && <div className="feature-stack" role="status">
        <p>训练搭子账号已永久删除。</p>
        {account_deleted === "apple" && <p className="muted">如需撤销 Apple 登录授权，请在 iPhone 打开「设置 → 你的姓名 → 通过 Apple 登录」，选择「训练搭子」后点「删除」。</p>}
      </div>}
      <OAuthControls mode="login" notice={oauthNotice(auth)} returnTo={returnTo} />
      <p className="muted">已有访问码？先用原账号登录，再到设置绑定登录方式。</p>
      <SignInForm returnTo={returnTo} />
      <p className="muted"><a href="/privacy">隐私说明</a> · <a href="/support">应用支持</a></p>
      {/* A plain link loads the page. next/link does nothing on these server-rendered pages. */}
      {/* eslint-disable-next-line @next/next/no-html-link-for-pages */}
      {!app && <a className="button outline" href="/">返回首页</a>}
    </section>
  </main></div>;
}
