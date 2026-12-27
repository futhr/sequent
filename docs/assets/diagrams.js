// ExDoc also fires this event when the reader follows a link in the sidebar.
(() => {
  let loading
  let nextId = 0

  function loadMermaid() {
    return new Promise((resolve, reject) => {
      const script = document.createElement("script")
      script.src = "https://cdn.jsdelivr.net/npm/mermaid@13.0.0/dist/mermaid.min.js"
      script.integrity = "sha384-TxQHtmX41zT7+Usuq2Lc2q3Scx8O5jnvSSzQp9Gc4i6ikEsihcZ8gi3eLehP3b5F"
      script.crossOrigin = "anonymous"
      script.onload = () => resolve(window.mermaid)
      script.onerror = reject
      document.head.append(script)
    })
  }

  window.addEventListener("exdoc:loaded", async () => {
    const blocks = document.querySelectorAll("pre > code.mermaid")
    if (!blocks.length) return

    // Mermaid also scans .mermaid on load. Claim the source before that scan.
    blocks.forEach(block => block.classList.replace("mermaid", "mermaid-source"))
    loading ??= loadMermaid()
    const mermaid = await loading.catch(() => null)
    if (!mermaid) return

    mermaid.initialize({
      startOnLoad: false,
      securityLevel: "strict",
      theme: document.body.classList.contains("dark") ? "dark" : "neutral",
      flowchart: { rankSpacing: 32, nodeSpacing: 18, curve: "linear" }
    })

    for (const block of blocks) {
      if (!block.isConnected) continue
      const figure = document.createElement("figure")
      figure.style.cssText = "text-align:center;margin:1.5rem 0"
      try {
        const { svg } = await mermaid.render("sequent-flow-" + nextId++, block.textContent)
        figure.innerHTML = svg
        block.parentElement.replaceWith(figure)
      } catch (error) {
        // Keep the readable source if one diagram fails.
        console.warn("Could not render a Mermaid diagram", error)
      }
    }
  })
})()
