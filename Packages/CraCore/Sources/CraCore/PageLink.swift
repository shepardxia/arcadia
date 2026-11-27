/// Link hit testing shared by Peek, hover previews and live Easel cards.
public enum PageLink {
    public static let script = """
    const deepestElement = find => {
      let element = find(document);
      while (element?.shadowRoot) {
        const inner = find(element.shadowRoot);
        if (!inner || inner === element) break;
        element = inner;
      }
      return element;
    };
    const enclosingLink = element => {
      for (let e = element; e; e = e.assignedSlot || e.parentElement || e.getRootNode().host) {
        if (e.matches('a[href], area[href]')) return e;
      }
      return null;
    };
    const linkAt = (x, y) => enclosingLink(deepestElement(root => root.elementFromPoint(x, y)));
    const linkAddress = a => typeof a.href === 'string' ? a.href : new URL(a.href.baseVal, a.baseURI).href;
    """
}
