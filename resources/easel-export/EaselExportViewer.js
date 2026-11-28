// Renders an exported Easel from the JSON embedded in index.html. Mirrors the layout rules of the
// native editor: object frames are fractions of the document width, and 1rem is one Easel point
// (the document is 1000 points wide), so everything scales with the viewport.
(function () {
  "use strict";

  const EASEL_WIDTH_POINTS = 1000;
  const SYSTEM_FONT_STACK = '-apple-system, BlinkMacSystemFont, "Inter", "Segoe UI", Roboto, Helvetica, Arial, sans-serif';

  // From EaselTextView.swift sizeForParagraphStyle / baseFontForParagraphStyle.
  const TEXT_PARAMS = {
    mono: {
      family: '"Space Mono", ui-monospace, Menlo, monospace',
      lineHeight: 1.48,
      styles: { ultra: [80, "bold"], h0: [60, "bold"], h1: [44, "bold"], h2: [24, "bold"], body: [15, "normal"] },
    },
    fancy: {
      family: '"EB Garamond", Garamond, Georgia, serif',
      lineHeight: 1.32,
      styles: { ultra: [80, "normal"], h0: [60, "normal"], h1: [48, "normal"], h2: [28, "normal"], body: [16, "normal"] },
    },
    hip: {
      family: '"Inter", ' + SYSTEM_FONT_STACK,
      lineHeight: 1.28,
      styles: { ultra: [80, "900"], h0: [60, "900"], h1: [44, "900"], h2: [21, "bold"], body: [18, "normal"] },
    },
    clean: {
      family: SYSTEM_FONT_STACK,
      lineHeight: 1.2,
      styles: { ultra: [80, "800"], h0: [60, "800"], h1: [44, "800"], h2: [24, "bold"], body: [15, "normal"] },
    },
  };

  const OPEN_ICON = "M5 3h8v8h-2V6.4l-6.3 6.3-1.4-1.4L9.6 5H5z";

  const DEFAULT_SHAPE_COLORS = { rectangle: "lightGreen", circle: "red", arrow: "lightBlue", freehand: "black" };

  function main() {
    const data = JSON.parse(document.getElementById("easel-data").textContent);
    const root = document.getElementById("easel");
    root.dataset.palette = data.palette || "chill";

    const bottom = Math.max(0.25, ...data.objects.map((object) => object.frame.y + object.frame.height));
    root.style.height = toViewportWidth(bottom + 0.25);

    for (const object of data.objects) {
      root.appendChild(renderObject(object));
    }

    document.fonts.ready.then(fitAllText);
    let resizeTimer;
    window.addEventListener("resize", () => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(fitAllText, 100);
    });
  }

  function toViewportWidth(fraction) {
    return `${fraction * 100}vw`;
  }

  // MARK: - Objects

  function renderObject(object) {
    const frame = element("div", "object");
    frame.style.left = toViewportWidth(object.frame.x);
    frame.style.top = toViewportWidth(object.frame.y);
    frame.style.width = toViewportWidth(object.frame.width);
    frame.style.height = toViewportWidth(object.frame.height);
    frame.style.zIndex = object.zIndex;
    frame.appendChild(renderContent(object.content, object.frame));
    return frame;
  }

  function renderContent(content, frame) {
    switch (content.type) {
      case "text":
        return renderText(content);
      case "richText":
        return renderRichText(content);
      case "shape":
        return renderShape(content, frame);
      case "image":
        return renderImage(content);
      case "webCard":
        return renderWebCard(content);
      case "browser":
        return renderBrowser(content);
      case "link":
        return content.video && embedURL(content.video.url) ? renderVideo(content) : renderLink(content);
      default:
        return renderShape({ kind: "rectangle", color: "gray" }, frame);
    }
  }

  // MARK: - Text

  function textBox(content) {
    const params = TEXT_PARAMS[content.fontFamily] || TEXT_PARAMS.clean;
    const [presetSize, weight] = params.styles[content.paragraphStyle] || params.styles.body;
    const pointSize = Number.isFinite(content.pointSize) && content.pointSize > 0 ? content.pointSize : presetSize;
    const text = element("div", "text");
    text.style.fontFamily = params.family;
    text.style.fontWeight = content.fontWeight ?? weight;
    if (Number.isFinite(content.horizontalInset)) text.style.paddingInline = `${content.horizontalInset}rem`;
    text.style.lineHeight = params.lineHeight;
    text.style.textAlign = content.alignment || (content.paragraphStyle === "body" ? "left" : "center");
    if (content.hexColor || content.color) text.style.color = content.hexColor || `var(--easel-${content.color})`;
    text.style.fontSize = `${pointSize}rem`;
    text.dataset.maxPointSize = pointSize;
    return text;
  }

  function renderText(content) {
    const text = textBox(content);
    let offset = 0;
    for (const run of content.emphasis || []) {
      if (!Number.isSafeInteger(run.start) || !Number.isSafeInteger(run.length) || run.start < offset ||
          run.length <= 0 || run.start + run.length > content.string.length) continue;
      if (offset < run.start) text.append(content.string.slice(offset, run.start));
      const formats = [];
      for (const type of ["bold", "italic", "underline", "strikethrough"]) {
        if (run[type]) formats.push({ type });
      }
      appendRun(text, content.string.slice(run.start, run.start + run.length), formats, run.link);
      offset = run.start + run.length;
    }
    text.append(content.string.slice(offset));
    return text;
  }

  // Text boxes have fixed frames in Easel, so the editor shrinks text that would overflow. Because every
  // dimension here is proportional to the viewport, a size that fits at one width fits at every width.
  function fitAllText() {
    for (const text of document.querySelectorAll(".text[data-max-point-size]")) {
      fitText(text, Number(text.dataset.maxPointSize));
    }
  }

  function fitText(text, maxPointSize) {
    const maxHeight = text.clientHeight + maxPointSize * 0.11 * pointSizeInPixels();
    text.style.fontSize = `${maxPointSize}rem`;
    if (text.scrollHeight <= maxHeight) return;

    let low = Math.min(0.1, maxPointSize);
    let high = maxPointSize;
    while (high - low > 0.05) {
      const middle = (high + low) / 2;
      text.style.fontSize = `${middle}rem`;
      if (text.scrollHeight > maxHeight) {
        high = middle;
      } else {
        low = middle;
      }
    }
    text.style.fontSize = `${low}rem`;
  }

  function pointSizeInPixels() {
    return document.documentElement.clientWidth / EASEL_WIDTH_POINTS;
  }

  // MARK: - Rich text

  const BLOCK_FORMATS = new Set(["h1", "h2", "h3", "unorderedList", "orderedList"]);

  function renderRichText(content) {
    // Inline marks on a canvas text box keep its original insets, font metrics and fitting.
    if (Number.isFinite(content.pointSize) && content.pointSize > 0 &&
        !content.formats.some((format) => BLOCK_FORMATS.has(format.type))) {
      const paragraph = { text: content.text, location: 0, length: content.text.length };
      return renderInlineRuns(textBox(content), paragraph, content.formats);
    }
    const container = element("div", "richtext");
    if (Number.isFinite(content.pointSize) && content.pointSize > 0) container.style.fontSize = `${content.pointSize}rem`;
    if (content.fontFamily && TEXT_PARAMS[content.fontFamily]) container.style.fontFamily = TEXT_PARAMS[content.fontFamily].family;
    if (content.hexColor || content.color) container.style.color = content.hexColor || `var(--easel-${content.color})`;
    const paragraphs = splitParagraphs(content.text).map((paragraph) => ({
      ...paragraph,
      block: content.formats.find((format) => BLOCK_FORMATS.has(format.type) && overlaps(format, paragraph)),
    }));

    let index = 0;
    while (index < paragraphs.length) {
      const paragraph = paragraphs[index];
      const listType = paragraph.block && paragraph.block.type.endsWith("List") ? paragraph.block.type : null;
      if (!listType) {
        const tag = paragraph.block ? paragraph.block.type : "p";
        container.appendChild(renderInlineRuns(element(tag), paragraph, content.formats));
        index += 1;
        continue;
      }

      const list = element(listType === "orderedList" ? "ol" : "ul");
      while (index < paragraphs.length && paragraphs[index].block && paragraphs[index].block.type === listType) {
        const item = renderInlineRuns(element("li"), paragraphs[index], content.formats);
        item.style.marginLeft = `${(paragraphs[index].block.level || 0) * 1.4}em`;
        list.appendChild(item);
        index += 1;
      }
      container.appendChild(list);
    }
    return container;
  }

  function splitParagraphs(text) {
    const paragraphs = [];
    let start = 0;
    for (const line of text.split("\n")) {
      paragraphs.push({ text: line, location: start, length: line.length });
      start += line.length + 1;
    }
    return paragraphs;
  }

  function overlaps(range, paragraph) {
    const paragraphEnd = paragraph.location + Math.max(paragraph.length, 1);
    return range.location < paragraphEnd && range.location + range.length > paragraph.location;
  }

  function renderInlineRuns(block, paragraph, formats) {
    const inlineFormats = formats.filter((format) => !BLOCK_FORMATS.has(format.type) && overlaps(format, paragraph));
    const boundaries = new Set([0, paragraph.text.length]);
    for (const format of inlineFormats) {
      const start = format.location - paragraph.location;
      boundaries.add(Math.max(0, start));
      boundaries.add(Math.min(paragraph.text.length, start + format.length));
    }
    const offsets = Array.from(boundaries).sort((a, b) => a - b);
    for (let i = 1; i < offsets.length; i++) {
      const start = offsets[i - 1];
      const active = inlineFormats.filter((format) => covers(format, paragraph.location + start));
      const link = active.find((format) => format.type === "link");
      const linkStart = link ? link.location - paragraph.location : 0;
      const url = link && (link.url || ensureScheme(paragraph.text.slice(Math.max(0, linkStart), linkStart + link.length).trim()));
      appendRun(block, paragraph.text.slice(start, offsets[i]), active, url);
    }
    return block;
  }

  function covers(range, position) {
    return position >= range.location && position < range.location + range.length;
  }

  function appendRun(block, text, formats, url) {
    let parent = block;
    const href = url && safeURL(url);
    if (href) {
      let anchor = block.lastChild;
      if (anchor?.tagName !== "A" || anchor.href !== href) {
        anchor = element("a");
        anchor.href = href;
        anchor.target = "_blank";
        anchor.rel = "noopener";
        block.appendChild(anchor);
      }
      parent = anchor;
    }
    let run = document.createTextNode(text);
    for (const format of formats) {
      switch (format.type) {
        case "bold":
          run = wrap(run, "strong");
          break;
        case "italic":
          run = wrap(run, "em");
          break;
        case "underline":
        case "strikethrough":
          run = wrap(run, "span", format.type);
          break;
      }
    }
    parent.appendChild(run);
  }

  function ensureScheme(url) {
    return /^[a-z][a-z0-9+.-]*:/i.test(url) ? url : `https://${url}`;
  }

  // MARK: - Shapes

  function renderShape(content, frame) {
    const width = frame.width * EASEL_WIDTH_POINTS;
    const height = frame.height * EASEL_WIDTH_POINTS;
    const color = content.color || DEFAULT_SHAPE_COLORS[content.kind] || "black";
    const fill = content.hexColor || `var(--easel-${color})`;
    const stroke = color === "white" ? "var(--easel-white-stroke)" : fill;

    const svg = svgElement("svg", { class: "shape", viewBox: `0 0 ${width} ${height}`, role: "img" });
    const strokeAttributes = { stroke, "stroke-width": 2.5, "stroke-linejoin": "round", "stroke-linecap": "round" };

    switch (content.kind) {
      case "rectangle":
        svg.appendChild(svgElement("rect", { width, height, fill, "fill-opacity": 0.75, ...strokeAttributes }));
        break;
      case "circle":
        svg.appendChild(svgElement("ellipse", { cx: width / 2, cy: height / 2, rx: width / 2, ry: height / 2, fill, "fill-opacity": 0.75, ...strokeAttributes }));
        break;
      case "freehand": {
        const points = (content.points || []).map((point) => `${point.x * width},${point.y * height}`).join(" ");
        svg.appendChild(svgElement("polyline", { points, fill: "none", ...strokeAttributes }));
        break;
      }
      case "arrow":
        svg.appendChild(svgElement("path", { d: arrowPath(content.arrow, width, height), fill: "none", ...strokeAttributes }));
        break;
    }
    return svg;
  }

  // Adapted from CGPath+Easel.swift: a line with two flare strokes at the tip.
  function arrowPath(arrow, width, height) {
    const start = { x: arrow.start.x * width, y: arrow.start.y * height };
    const end = { x: arrow.end.x * width, y: arrow.end.y * height };
    const toStart = { x: start.x - end.x, y: start.y - end.y };
    const length = Math.hypot(toStart.x, toStart.y) || 1;
    const flareLength = Math.min(32, 0.3 * length) / length;
    const flare = { x: toStart.x * flareLength, y: toStart.y * flareLength };
    const nubOne = add(end, rotate(flare, Math.PI / 4));
    const nubTwo = add(end, rotate(flare, -Math.PI / 4));
    return `M${start.x},${start.y} L${end.x},${end.y} M${nubOne.x},${nubOne.y} L${end.x},${end.y} L${nubTwo.x},${nubTwo.y}`;
  }

  function rotate(point, radians) {
    return {
      x: point.x * Math.cos(radians) - point.y * Math.sin(radians),
      y: point.x * Math.sin(radians) + point.y * Math.cos(radians),
    };
  }

  function add(a, b) {
    return { x: a.x + b.x, y: a.y + b.y };
  }

  // MARK: - Images

  function renderImage(content) {
    if (!content.src) {
      return placeholder(content.altText || "Image unavailable");
    }
    const image = element("img", "image");
    image.src = content.src;
    image.alt = content.altText || "";
    return image;
  }

  function placeholder(text) {
    const box = element("div", "placeholder");
    box.textContent = text;
    return box;
  }

  // MARK: - Web cards

  function renderWebCard(content) {
    const card = element("div", "card webcard");

    const url = safeURL(content.url);
    function sourceLabel(className) {
      const node = element(url ? "a" : "span", className);
      if (url) {
        node.href = url;
        node.target = "_blank";
        node.rel = "noopener";
      }
      return node;
    }
    const link = sourceLabel("webcard-link");
    if (content.image && content.image.src) {
      const image = element("img", "webcard-image");
      image.src = content.image.src;
      image.alt = content.image.altText || content.title || "";
      link.appendChild(image);
    } else {
      link.appendChild(placeholder(content.title || hostname(content.url)));
    }
    card.appendChild(link);

    const overlay = element("div", "webcard-overlay");
    if (content.favicon && content.favicon.src) {
      const favicon = element("img", "webcard-favicon");
      favicon.src = content.favicon.src;
      favicon.alt = "";
      overlay.appendChild(favicon);
    }
    const title = sourceLabel("webcard-title");
    title.textContent = content.title || hostname(content.url);
    overlay.appendChild(title);

    if (url) {
      const open = iconButton("a", OPEN_ICON, "Open link");
      open.href = url;
      open.target = "_blank";
      open.rel = "noopener";
      overlay.appendChild(open);
    }

    card.appendChild(overlay);
    return card;
  }

  // MARK: - Browser objects

  function renderBrowser(content) {
    const card = element("div", "card browser");
    const bar = element("div", "browser-bar");
    const link = element("a");
    const browserURL = safeURL(content.url);
    if (browserURL) {
      link.href = browserURL;
      link.target = "_blank";
      link.rel = "noopener";
      link.textContent = content.url;
    } else {
      link.textContent = "Empty browser";
    }
    bar.appendChild(link);
    card.appendChild(bar);

    if (browserURL) {
      const frame = element("iframe", "browser-frame");
      frame.src = browserURL;
      frame.title = content.url;
      card.appendChild(frame);
    }
    return card;
  }

  // MARK: - Links and videos

  function renderLink(content) {
    const card = element("a", "card link");
    card.href = safeURL(content.source);
    card.target = "_blank";
    card.rel = "noopener";

    const image = element("div", "link-image");
    if (content.image && content.image.src) {
      image.style.backgroundImage = `url("${encodeURI(content.image.src)}")`;
    }
    card.appendChild(image);

    const labels = element("div", "link-labels");
    labels.appendChild(textElement("div", "link-title", content.title || ""));
    labels.appendChild(textElement("div", "link-description", content.description || ""));
    labels.appendChild(textElement("div", "link-host", hostname(content.source)));
    card.appendChild(labels);
    return card;
  }

  function renderVideo(content) {
    const card = element("div", "card video");
    const frame = element("iframe", "video-frame");
    frame.src = embedURL(content.video.url);
    frame.allowFullscreen = true;
    frame.title = content.title || "Video";
    if (content.video.size && content.video.size.height) {
      frame.style.aspectRatio = `${content.video.size.width} / ${content.video.size.height}`;
    }
    card.appendChild(frame);

    const details = element("a", "video-details");
    details.href = safeURL(content.source);
    details.target = "_blank";
    details.rel = "noopener nofollow";
    details.appendChild(textElement("span", "video-title", content.title || ""));
    details.appendChild(textElement("span", "video-host", hostname(content.source)));
    card.appendChild(details);
    return card;
  }

  // Returns the embeddable player URL for the supported video hosts, or null if the video can't be framed here.
  function embedURL(videoURL) {
    let url;
    try {
      url = new URL(videoURL);
    } catch (error) {
      return null;
    }
    if (!["https:", "http:"].includes(url.protocol)) return null;
    const host = url.hostname.replace(/^www\./, "");

    if (host === "youtube.com" || host === "m.youtube.com" || host === "youtu.be") {
      const parts = url.pathname.split("/").filter(Boolean);
      const [route, video] = parts;
      let id;
      if (host === "youtu.be") id = route;
      else if (route === "watch") id = url.searchParams.get("v");
      else if (parts.length === 2 && ["embed", "shorts", "live", "v"].includes(route)) id = video;
      return id && /^[A-Za-z0-9_-]+$/.test(id) ? `https://www.youtube.com/embed/${id}` : null;
    }
    if (host === "vimeo.com" || host === "player.vimeo.com") {
      const id = url.pathname.split("/").filter(Boolean).pop();
      if (!id || !/^\d+$/.test(id)) return null;
      const player = new URL(`https://player.vimeo.com/video/${id}`);
      if (url.searchParams.has("h")) player.searchParams.set("h", url.searchParams.get("h"));
      return player.href;
    }
    if (host === "twitch.tv" || host === "player.twitch.tv") {
      // Twitch requires the embedding hostname, which doesn't exist when the export is opened from disk.
      if (!location.hostname) return null;
      url.searchParams.set("parent", location.hostname);
      return url.toString();
    }
    if (host === "dailymotion.com") {
      url.searchParams.set("autoplay", "false");
      return url.toString();
    }
    return null;
  }

  // MARK: - DOM helpers

  function element(tag, className) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    return node;
  }

  function textElement(tag, className, text) {
    const node = element(tag, className);
    node.textContent = text;
    return node;
  }

  function wrap(node, tag, className) {
    const wrapper = element(tag, className);
    wrapper.appendChild(node);
    return wrapper;
  }

  function iconButton(tag, iconPath, label) {
    const button = element(tag, "chip");
    setIconButton(button, iconPath, label);
    return button;
  }

  function setIconButton(button, iconPath, label) {
    button.replaceChildren(svgElement("svg", { viewBox: "0 0 16 16", "aria-hidden": "true" }));
    button.firstChild.appendChild(svgElement("path", { d: iconPath }));
    button.title = label;
    button.setAttribute("aria-label", label);
  }

  function svgElement(tag, attributes) {
    const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
    for (const [name, value] of Object.entries(attributes)) {
      node.setAttribute(name, value);
    }
    return node;
  }

  // Easel data can come from collaborators, so only plain web and mail links are allowed as destinations.
  function safeURL(urlString) {
    try {
      var url = new URL(urlString);
      return ["http:", "https:", "mailto:"].includes(url.protocol) ? url.toString() : "";
    } catch (error) {
      return "";
    }
  }

  function hostname(urlString) {
    try {
      return new URL(urlString).hostname.replace(/^www\./, "");
    } catch (error) {
      return urlString || "";
    }
  }

  main();
})();
