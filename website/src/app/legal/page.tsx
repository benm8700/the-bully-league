import type { Metadata } from "next";

// Replace this one value when the support inbox exists. It is used everywhere
// the page gives a contact address.
const SUPPORT_EMAIL = "thebullyleague.help@gmail.com";

const LAST_UPDATED = "December 17, 2026";

export const metadata: Metadata = {
  title: "Terms & Privacy — The Bully League",
};

function H2({ id, children }: { id?: string; children: React.ReactNode }) {
  return (
    <h2 id={id} className="text-xl font-bold mt-10 mb-3 scroll-mt-20">
      {children}
    </h2>
  );
}

function H3({ children }: { children: React.ReactNode }) {
  return <h3 className="text-base font-semibold mt-6 mb-2">{children}</h3>;
}

function P({ children }: { children: React.ReactNode }) {
  return <p className="text-sm text-foreground/80 leading-relaxed mb-3">{children}</p>;
}

function Li({ children }: { children: React.ReactNode }) {
  return <li className="text-sm text-foreground/80 leading-relaxed mb-1">{children}</li>;
}

function Ul({ children }: { children: React.ReactNode }) {
  return <ul className="list-disc pl-5 mb-3">{children}</ul>;
}

function SupportEmail() {
  return (
    <a className="underline" href={`mailto:${SUPPORT_EMAIL}`}>
      {SUPPORT_EMAIL}
    </a>
  );
}

export default function LegalPage() {
  return (
    <main className="flex-1 px-6 py-16">
      <div className="max-w-2xl mx-auto">
        {/* Legal review still pending: this text was written to match how the
            app actually works (checked against the code on the date below) but
            has not yet been reviewed by a lawyer. Get it reviewed before any
            public launch. */}
        <h1 className="text-3xl font-bold mb-2">Terms of Service & Privacy Policy</h1>
        <p className="text-sm text-foreground/50 mb-1">Last updated: {LAST_UPDATED}</p>
        <p className="text-sm text-foreground/50 mb-6">
          Jump to: <a className="underline" href="#terms">Terms of Service</a> ·{" "}
          <a className="underline" href="#privacy">Privacy Policy</a>
        </p>

        <H2 id="terms">Terms of Service</H2>

        <H3>1. Who can use The Bully League</H3>
        <P>
          You must be 18 or older to use The Bully League. At sign-up we ask your app store
          (Google Play Age Signals on Android, Apple&apos;s Declared Age Range on iPhone) whether
          you are 18 or older. If it says you are under 18, you cannot create an account. If it
          gives no answer, you confirm you are 18 or older yourself before you can play. We never
          ask for your birthdate.
        </P>

        <H3>2. Your account</H3>
        <P>
          You sign up with a username, email address, password and mobile number, which we check
          with a code sent by text message. One account per phone number. Before you play you
          also accept our content rules (&quot;Before you roast&quot;). You are responsible for
          keeping your login safe and for what happens on your account.
        </P>
        <P>
          To play ranked battles against strangers you also set up a battle card: a name, where
          you are from (country, plus an optional city and state), an optional &quot;about
          me&quot;, a clear selfie of your face and a 60-second intro video. The selfie and intro
          video are checked automatically before they go live (see the Privacy Policy). Roasting
          a friend only needs an account.
        </P>

        <H3>3. Mature content and free speech</H3>
        <P>
          This is a comedy roast platform. Offensive language, slurs used in a comedic context,
          and no-holds-barred material are allowed by design. We do not filter what people say in
          a battle, and by using the app you accept that you will hear this kind of content. What
          is <em>not</em> allowed: deliberate hate or bigotry not in service of comedy, sustained
          targeted harassment beyond the roast itself, sexual content involving minors, nudity,
          threats, doxxing, or anything else outside the format. Profile text (your name and about
          me) is held to a stricter standard: hate speech and anything sexualising children is
          removed. Reports are reviewed by a person. We can suspend or ban an account at our
          discretion, and you can appeal a ban from inside the app.
        </P>

        <H3>4. Battles, recording and judging</H3>
        <P>
          Battles are live video and audio calls between two players. Ranked battles and normal
          friend battles are <strong>recorded</strong>. Before every recorded battle you are shown
          a separate consent screen and must agree to being recorded before you can play. The
          recording is turned into a clip that other members judge inside the app: anyone except
          the two players can watch it and vote for a winner during a 24-hour window.
        </P>
        <P>
          <strong>Private friend battles.</strong> When you challenge a friend you can switch on
          &quot;Keep it private&quot;. A private battle is not recorded, cannot be watched live,
          is not judged, and no clip is made of it. It ends with no winner.
        </P>
        <P>
          <strong>Watching live.</strong> A ranked battle can be watched live by other signed-in
          members only if both players leave &quot;Let people watch this battle live&quot;
          switched on (on the consent screen, where it is on by default). Friend battles cannot
          be watched live.
        </P>

        <H3>5. Rights to your battle footage</H3>
        <P>
          When you consent to a recorded battle, you also give The Bully League permission to use,
          edit, clip and share footage from that battle, including posting highlight clips on our
          website and our own social media accounts (such as Instagram, TikTok and YouTube) and in
          our promotional material. Nothing is posted publicly until a person on our team has
          reviewed and approved it.
        </P>
        <P>
          For each of your battles you can choose how it may be used in what we post: fine to use
          as-is, <strong>blur me</strong> (your face is blurred in anything we post, your audio is
          kept), or <strong>leave me out</strong> (the battle is not posted at all). This choice
          covers what we post. It does not stop your opponent getting their own copy of the
          battle (see section 6).
        </P>

        <H3>6. Clips of your battles</H3>
        <P>
          You can watch your own recorded battles in the app (My Battles). A captioned,
          downloadable version that you can save to your phone and share is available to
          subscribers, and can also be unlocked with points. Your opponent can get the same clip
          of a battle you were both in. Once someone has saved a clip to their phone, we cannot
          recall that copy.
        </P>

        <H3>7. Removing a clip</H3>
        <P>
          You can ask us to take down a clip of a battle you were in, and we will. This is not at
          our discretion. There are two routes and they work differently on purpose:
        </P>
        <Ul>
          <Li>
            <strong>&quot;I&apos;d rather this wasn&apos;t posted.&quot;</strong> A preference that
            works <em>before</em> a clip is public. It is open until judging on that battle closes,
            so you decide before you know the result, and it is limited to a small number per
            month.
          </Li>
          <Li>
            <strong>&quot;This is harming me.&quot;</strong> Harassment, doxxing, a false factual
            claim, or brigading. <strong>No deadline and no limit.</strong> This one also takes
            down a clip that is already public.
          </Li>
        </Ul>
        <P>
          Removing a clip does not change the result of the battle. If you are in the UK or EU,
          your legal right to withdraw consent is separate from all of the above and is not limited
          by the deadline or the monthly cap. Contact us (section 13 below) and we will deal with
          it.
        </P>

        <H3>8. Points, ranking and prizes</H3>
        <P>
          Your rank and rating come from how you do in battles and cannot be bought. Points are a
          separate in-app currency that you earn by playing, winning, judging, keeping streaks,
          completing daily challenges and inviting friends. Points cannot currently be bought and
          have no cash value. They can be spent on things like captioned clips. They never affect
          matchmaking, your rating or the outcome of a battle. Any tournaments are contests of
          skill decided by judges, not chance. No real-money prizes are offered today. If that
          changes, extra terms and eligibility rules will apply.
        </P>

        <H3>9. Subscriptions and payments</H3>
        <P>
          Nothing in the app charges money today. We may offer an optional paid subscription in
          the future. If we do, it will be billed through Apple&apos;s or Google&apos;s standard
          subscription systems, the price and what it includes will be shown before you buy, and
          their cancellation and refund rules will apply. A subscription will never change how a
          battle itself is played or judged.
        </P>

        <H3>10. Blocking and reporting</H3>
        <P>
          You can block any player. A block is private (the other person is not told) and means
          you are never paired with each other again and cannot find each other in search. You
          can report a player or a battle from inside the app. Reports go to our team for review.
        </P>

        <H3>11. Ending your account</H3>
        <P>
          You can delete your account at any time from inside the app (see the Privacy Policy for
          exactly what that removes). We may suspend or close an account that breaks these terms.
        </P>

        <H3>12. Disclaimers</H3>
        <P>
          The app is provided &quot;as is.&quot; We don&apos;t guarantee uninterrupted service, and
          we&apos;re not responsible for what other users say in a battle. You use the app knowing
          it features unfiltered, potentially offensive comedy.
        </P>

        <H3>13. Contact</H3>
        <P>
          Questions about these terms: use Support &amp; Feedback in the app, or email{" "}
          <SupportEmail />.
        </P>

        <H2 id="privacy">Privacy Policy</H2>

        <P>
          This policy explains what The Bully League collects, why, who can see it, and how to
          delete it. We do not show ads, we do not sell your data, and we do not use third-party
          advertising, tracking or analytics tools in the app.
        </P>

        <H3>1. Information we collect</H3>
        <P>
          <strong>When you sign up:</strong>
        </P>
        <Ul>
          <Li>
            Your username, email address and password. Logins are handled by Firebase
            Authentication (Google); we never see or store your password.
          </Li>
          <Li>
            Your mobile number, verified with a text-message code. It is stored privately and is
            never shown to other users.
          </Li>
          <Li>
            How your age was confirmed: either a pass from your app store&apos;s age check or your
            own confirmation that you are 18 or older. We do not collect your birthdate.
          </Li>
          <Li>That you accepted our content rules, and when.</Li>
        </Ul>
        <P>
          <strong>Your battle card</strong> (needed for ranked battles):
        </P>
        <Ul>
          <Li>A name you choose to show opponents.</Li>
          <Li>
            Where you are from: your country (pre-filled from your phone&apos;s region setting,
            which you can change), and optionally your city and state. We do not use your
            phone&apos;s GPS or track your location.
          </Li>
          <Li>An optional &quot;about me&quot;.</Li>
          <Li>A selfie of your face.</Li>
          <Li>A 60-second intro video of you.</Li>
        </Ul>
        <P>
          <strong>When you use the app:</strong>
        </P>
        <Ul>
          <Li>
            Battle recordings (video and audio) of ranked and normal friend battles, and the clips
            made from them. Private friend battles are not recorded.
          </Li>
          <Li>
            Automatic transcripts of what was said in a recorded battle, made when a clip is
            captioned.
          </Li>
          <Li>
            Your battle history and results, your rank and rating over time, your votes and emoji
            ratings as a judge, who you follow and who follows you, your points, streaks and daily
            challenge progress, and who invited you (if anyone).
          </Li>
          <Li>
            Your settings and choices: recording consent, live-watching, how each battle may be
            used in our posts, privacy switches, and the players you have blocked.
          </Li>
          <Li>Reports you make or that are made about you, ban appeals, and support messages.</Li>
          <Li>A push notification token for your device, so we can send you alerts.</Li>
        </Ul>
        <P>
          <strong>Contacts (only if you choose).</strong> If you use &quot;Find friends from
          contacts&quot; and allow access, your phone turns each number in your address book into
          a one-way scrambled code (a hash) before anything is sent. We use those codes only to
          tell you which of your contacts are already members. We do not store your contacts or the
          codes, and names and emails never leave your phone. Invites are text messages you send
          yourself from your own phone.
        </P>

        <H3>2. How we use your information</H3>
        <Ul>
          <Li>To run your account and sign you in.</Li>
          <Li>
            To run battles: matchmaking, live video, recording, making clips, judging, ranking and
            points.
          </Li>
          <Li>
            To show your battle card to the opponent you are matched with, so they have something
            to roast you about.
          </Li>
          <Li>
            To keep the app safe: checking photos, videos and battles for nudity, checking profile
            text, handling reports and blocks, enforcing bans, and stopping fake accounts and vote
            manipulation.
          </Li>
          <Li>
            To send you notifications (for example a challenge, a battle ready to start, or a
            verdict). You can turn these off in the app or in your phone&apos;s settings.
          </Li>
          <Li>To review and post highlight clips, as described in the Terms.</Li>
          <Li>To answer support requests.</Li>
        </Ul>

        <H3>3. Automated safety checks</H3>
        <Ul>
          <Li>
            Your selfie and intro video are checked by Google Cloud Vision for nudity and explicit
            content before they go live; the selfie is also checked to make sure it shows a face.
          </Li>
          <Li>
            During a live battle, your phone sends still frames of the other player&apos;s video
            every few seconds to the same check. These frames are checked and not stored. Blatant
            nudity ends the battle.
          </Li>
          <Li>
            Clips are checked for nudity again before they can be shared or posted, and a clip that
            fails can be pulled.
          </Li>
          <Li>
            When a clip is captioned, its transcript is also scanned for slurs, only to warn our
            team before a clip is posted to our own social media accounts. It never removes a
            battle or blocks your own clip.
          </Li>
          <Li>Profile text is checked for hate speech and content sexualising children.</Li>
        </Ul>
        <P>
          A person on our team reviews reports and decides on bans.
        </P>

        <H3>4. What other people can see</H3>
        <Ul>
          <Li>
            <strong>Any member:</strong> your username, selfie, rank, title, follower count and
            leaderboard position. Our website also shows the leaderboard (username, title and
            rating) and a list of recent battles by username and result.
          </Li>
          <Li>
            <strong>An opponent you are matched with:</strong> your battle card, including your
            name, city/state and country, about me, selfie and intro video. Your location is only
            shown to an opponent.
          </Li>
          <Li>
            <strong>Judges:</strong> the clip of a recorded battle you were in, during its 24-hour
            judging window.
          </Li>
          <Li>
            <strong>Live watchers:</strong> a ranked battle as it happens, only if both players
            allowed it.
          </Li>
          <Li>
            <strong>The public:</strong> only highlight clips our team has reviewed and posted, on
            our website and social media.
          </Li>
        </Ul>
        <P>
          <strong>Search by name.</strong> Subscribers can search for players by username and see
          their photo and rank, nothing else. You can remove yourself from search in Settings &gt;
          Privacy (&quot;Let people find me by name&quot;). People you have blocked, or who have
          blocked you, never see you there.
        </P>
        <P>
          <strong>Your phone number</strong> is never shown to anyone. Friends who already have your
          number can see that you are on The Bully League and challenge you. You can turn this off
          in Settings &gt; Privacy (&quot;Let people who have my number find me&quot;).
        </P>
        <P>
          <strong>Private things:</strong> your votes (nobody can see who you voted for), your block
          list (the person you block is not told), and reports you make.
        </P>

        <H3>5. Services that process your data</H3>
        <P>
          We use a small number of service providers, each of which handles some of your data only
          to provide its part of the app:
        </P>
        <Ul>
          <Li>
            <strong>Google Firebase and Google Cloud</strong>: accounts and sign-in, text-message
            codes, database, file storage (photos, videos and recordings), server code, push
            notifications (Firebase Cloud Messaging), and Firebase App Check, which helps confirm
            requests come from the real app.
          </Li>
          <Li>
            <strong>Google Cloud Vision</strong>: the nudity and face checks described above.
          </Li>
          <Li>
            <strong>Google Cloud Speech-to-Text</strong>: transcribing battle audio to make
            captions.
          </Li>
          <Li>
            <strong>Agora</strong>: carries the live video and audio of battles and records them.
          </Li>
          <Li>
            <strong>Cloudflare Turnstile</strong>: checks that judging votes and live reactions come
            from a real person, not a bot.
          </Li>
          <Li>
            <strong>Apple and Google</strong>: the app stores&apos; age checks, and (if a
            subscription is ever offered) billing.
          </Li>
        </Ul>

        <H3>6. How long we keep things</H3>
        <Ul>
          <Li>
            Raw battle recordings, and clips that were never posted, are deleted automatically after
            7 days. The one exception: if a battle has been reported, we keep its recording until a
            person has reviewed the report, then delete it on the same schedule.
          </Li>
          <Li>Highlight clips we have posted are kept until they are taken down.</Li>
          <Li>
            Live safety-check frames and contact hashes are not kept at all.
          </Li>
          <Li>Everything else is kept while your account exists, then handled as below.</Li>
        </Ul>

        <H3>7. Deleting your account</H3>
        <P>
          You can delete your account from inside the app (Settings &gt; Account, or the bottom of
          your Profile). It takes effect immediately; there is no waiting period and no undo.
        </P>
        <P>
          <strong>What is deleted:</strong> your profile and battle card (name, location, about
          me), your selfie, photos and intro video, your phone number, your push tokens, your block
          list, your points history, rating history, streaks and challenge progress, your follows
          and followers, any place in a matchmaking queue, your own side of every battle recording,
          any clip that was never posted, your username (so someone else can use it), and your login
          (email, phone and password).
        </P>
        <P>
          <strong>What is kept,</strong> because a battle has two people in it and deleting one
          person must not erase the other:
        </P>
        <Ul>
          <Li>
            Battle records and results, because your opponents&apos; histories depend on them. You
            appear in them only as an unnamed deleted account.
          </Li>
          <Li>Votes you cast, because removing them would change other people&apos;s results.</Li>
          <Li>
            Moderation reports involving you, so deleting and re-joining cannot wipe a record.
          </Li>
          <Li>
            Highlight clips that were already posted before you deleted your account. If you want a
            posted clip taken down, use the clip removal process in the Terms (you can do this
            before deleting your account, or contact us afterwards).
          </Li>
          <Li>A note that a deletion happened, with no personal information in it.</Li>
        </Ul>

        <H3>8. Your rights</H3>
        <P>
          Depending on where you live (for example California under the CCPA/CPRA, or the UK and EU
          under the GDPR), you may have the right to access, correct, delete or get a copy of your
          personal data, and to object to or limit how it is used. You can delete your account
          yourself in the app. For anything else, contact us (section 12) and we will respond within
          the time the law requires. We do not sell or share your personal data for advertising.
        </P>

        <H3>9. Children</H3>
        <P>
          The Bully League is only for people 18 and older. We block sign-up when an app store tells
          us someone is under 18, and we do not knowingly collect data from anyone under 18. If you
          believe a minor has an account, report it and we will remove it.
        </P>

        <H3>10. Security</H3>
        <P>
          Data is encrypted in transit and at rest by our infrastructure providers. Phone numbers
          and block lists are kept in records that only our servers can read. No system is perfectly
          secure, and we can&apos;t guarantee absolute security.
        </P>

        <H3>11. Changes to this policy</H3>
        <P>
          We will update this page when the app changes. Material changes will be shown here with a
          new &quot;Last updated&quot; date.
        </P>

        <H3>12. Contact</H3>
        <P>
          Questions about your data or this policy: use Support &amp; Feedback in the app, or email{" "}
          <SupportEmail />.
        </P>
      </div>
    </main>
  );
}
