import PDFDocument from "pdfkit";

export type Receipt = {
  hall: string;
  branch: string;
  plan: string;
  invoice: string;
  number: string;
  amount: number;
  due: number;
  recorded: string;
  first: string;
  end: string;
  upi: boolean;
  online: boolean;
};
export function money(value: number) {
  return (
    "INR " +
    Math.floor(value / 100) +
    "." +
    String(value % 100).padStart(2, "0")
  );
}
export function clean(value: string) {
  return value.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, " ");
}

export function renderReceipt(row: Receipt): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({
      size: "A4",
      margin: 0,
      info: { Title: "Lefyi demo payment receipt", Author: "Lefyi" },
    });
    const chunks: Buffer[] = [];
    doc.on("data", (chunk: Buffer) => chunks.push(chunk));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);
    doc.registerFont(
      "regular",
      require.resolve("@expo-google-fonts/noto-sans/400Regular/NotoSans_400Regular.ttf"),
    );
    doc.registerFont(
      "bold",
      require.resolve("@expo-google-fonts/noto-sans/700Bold/NotoSans_700Bold.ttf"),
    );
    doc.registerFont(
      "dev",
      require.resolve("@expo-google-fonts/noto-sans-devanagari/400Regular/NotoSansDevanagari_400Regular.ttf"),
    );
    const ink = "#102A2B",
      teal = "#0F766E",
      muted = "#526764",
      white = "#FFFFFF";
    function text(
      s: string,
      x: number,
      y: number,
      size: number,
      color = ink,
      bold = false,
    ) {
      doc
        .font(bold ? "bold" : "regular")
        .fontSize(size)
        .fillColor(color)
        .text(s, x, y, { lineBreak: false });
    }
    function field(label: string, value: string, y: number) {
      text(label, 44, y, 10, muted, true);
      const runs = clean(value)
        .split(/([\u0900-\u097f]+)/u)
        .filter(Boolean);
      const face = (s: string) =>
        /[\u0900-\u097f]/u.test(s) ? "dev" : "regular";
      let size = 12;
      const width = () =>
        runs.reduce(
          (n, s) => n + doc.font(face(s)).fontSize(size).widthOfString(s),
          0,
        );
      while (size > 9 && width() > 356) size--;
      let x = 194;
      for (const run of runs) {
        doc.font(face(run)).fontSize(size).fillColor(ink);
        const runWidth = doc.widthOfString(run);
        if (x + runWidth <= 550) {
          doc.text(run, x, y, { lineBreak: false });
          x += runWidth;
          continue;
        }
        for (const part of new Intl.Segmenter("en", {
          granularity: "grapheme",
        }).segment(run)) {
          const w = doc.widthOfString(part.segment);
          if (x + w > 550) {
            x = 194;
            y += size + 4;
          }
          doc.text(part.segment, x, y, { lineBreak: false });
          x += w;
        }
      }
    }
    doc.rect(0, 0, 596, 106).fill(ink);
    text("Lefyi", 44, 27, 30, white, true);
    text("DEMO  /  HALL COLLECTIONS", 363, 42, 12, white, true);
    doc.rect(44, 130, 29, 4).fill(teal);
    text("Payment receipt", 44, 145, 23, ink, true);
    text("R-" + row.number, 44, 183, 11, muted);
    doc.roundedRect(44, 222, 507, 102, 9).fill("#EDF6F3");
    text(
      row.online ? "SIMULATED AMOUNT" : "AMOUNT RECEIVED",
      62,
      239,
      10,
      teal,
      true,
    );
    text(money(row.amount), 62, 259, 21, ink, true);
    text("BALANCE AT ISSUE", 325, 239, 10, muted, true);
    text(money(row.due), 325, 259, 21, ink, true);
    field(
      "Payment method",
      row.online ? "Simulated online payment" : row.upi ? "Manual UPI" : "Cash",
      352,
    );
    field("Recorded", row.recorded + " IST", 389);
    field("Invoice", row.invoice, 426);
    doc.rect(44, 467, 507, 1).fill("#D9E3E0");
    field("Hall", row.hall, 489);
    field("Branch", row.branch, 541);
    field("Membership plan", row.plan, 593);
    field("Session dates", row.first + " to " + row.end, 645);
    doc.rect(44, 698, 507, 1).fill("#D9E3E0");
    text(
      row.online
        ? "Simulation only. No funds moved."
        : row.upi
          ? "Matched manually by the owner without provider verification."
          : "Cash recorded at the hall.",
      44,
      719,
      11,
      teal,
      true,
    );
    text(
      "Demo receipt only. No tax applied. This is not a tax invoice.",
      44,
      749,
      10,
      muted,
    );
    text(
      "Later payments and refunds appear on the invoice.",
      44,
      769,
      10,
      muted,
    );
    doc.end();
  });
}
