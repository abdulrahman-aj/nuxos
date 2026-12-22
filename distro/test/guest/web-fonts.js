// Run by web-fonts.py in Firefox's privileged sandbox, which has InspectorUtils.
async function drawnFonts() {
    await document.fonts.ready;
    return [...document.querySelectorAll('[data-fonts]')].map(line => {
        const range = document.createRange();
        range.selectNodeContents(line);
        return {want: line.dataset.fonts.split('|'), text: line.textContent,
                got: InspectorUtils.getUsedFontFaces(range).map(face => face.CSSFamilyName)};
    });
}
