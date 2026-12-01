// misc.js (VHP demo box): links to the consoles on this host's other ports. Casdoor is served on 8443 and the
// RabbitMQ management UI on 15671 (both HTTPS, same host name as this page).
(function () {
    var host = window.location.hostname;
    var casdoor = document.getElementById("casdoorLink");
    var rabbit = document.getElementById("rabbitLink");
    if (casdoor) casdoor.href = "https://" + host + ":8443/";
    if (rabbit) rabbit.href = "https://" + host + ":15671/";
})();

function copyToClipboard(text) {
    var tempTextArea = document.createElement("textarea");
    tempTextArea.value = text;
    document.body.appendChild(tempTextArea);
    tempTextArea.select();
    tempTextArea.setSelectionRange(0, 99999); /* For mobile devices */
    document.execCommand("copy");
    document.body.removeChild(tempTextArea);
    alert("Copied to clipboard: " + text);
}
