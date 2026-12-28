// The two emails, and ways to send them.
export interface Email { to: string; subject: string; text: string }
export type SendEmail = (email: Email) => Promise<void>;

export const codeEmail = (app: string, to: string, code: string): Email => ({
  to, subject: `Your ${app} sign-in code`,
  text: `Your code is ${code.slice(0, 3)}-${code.slice(3)}\n\nIt works for 10 minutes, in the browser where you asked for it. We'll never ask you for it.\n\nIf you didn't ask to sign in to ${app}, ignore this email.\n`,
});

/** Anyone can name a company, so in an email a name can't hold a link. */
const plain = (name: string) => name.replace(/[.:/\\@]+(?=\S)/g, " ").slice(0, 50).trim();

export const inviteEmail = (app: string, to: string, company: string, from: string, link: string): Email => ({
  to, subject: `${from} invited you to ${app}`,
  text: `${from} invited you to join their company on ${app}. They call it "${plain(company)}".\n\nSign in with this email address (${to}) to answer:\n${link}\n\nThe invitation works for 7 days. If you don't know ${from}, ignore this email.\n`,
});

/** Sends with Amazon SES, signed in as the app's own AWS role. Needs @aws-sdk/client-sesv2. */
export function ses(from: string, options: { region?: string } = {}): SendEmail {
  let client: Promise<{ send: (email: Email) => Promise<unknown> }> | undefined;
  return async (email) => {
    client ??= import("@aws-sdk/client-sesv2").catch(() => {
      throw new Error("sending with SES needs the package @aws-sdk/client-sesv2");
    }).then(({ SESv2Client, SendEmailCommand }) => {
      const sesClient = new SESv2Client(options);
      return {
        send: ({ to, subject, text }) => sesClient.send(new SendEmailCommand({
          FromEmailAddress: from, Destination: { ToAddresses: [to] },
          Content: { Simple: { Subject: { Data: subject }, Body: { Text: { Data: text } } } },
        })),
      };
    });
    await (await client).send(email);
  };
}

/** The part of a Worker's `send_email` binding this uses. */
export interface EmailBinding { send(email: { to: string; from: string | { email: string; name: string }; subject: string; text: string }): Promise<unknown> }

/** Sends with Cloudflare's Email Service, from a Worker. */
export const cloudflareEmail = (binding: EmailBinding, from: string | { email: string; name: string }): SendEmail =>
  async ({ to, subject, text }) => void await binding.send({ to, from, subject, text });

/** Prints emails in the terminal, for your own machine. */
export const printEmail: SendEmail = async ({ to, subject, text }) => console.log(`\nEmail to ${to}: ${subject}\n\n${text}`);
