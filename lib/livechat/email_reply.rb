# frozen_string_literal: true

module Livechat
  # What a visitor wrote in an email reply, without the email it replies to.
  #
  # Mail clients quote the previous message under an attribution line ("On
  # Thu, Support <chat@example.com> wrote:"), a header block ("From: ...") or a
  # divider, and append signatures. None of that belongs in the chat, where the
  # previous messages are already above. This keeps the text above the first
  # of those and drops the rest.
  #
  # The attribution line is worded in the reader's language, so English
  # patterns alone would miss most of it. What every client does put in it is
  # the address being replied to, so a line naming one of `addresses` (ours:
  # the From and the Reply-To) and shaped like an attribution or a header
  # counts in any language.
  #
  # Plain text only. An HTML-only email is flattened to text first, after
  # removing the elements clients wrap their quotes in.
  module EmailReply
    ON_WROTE = /\AOn\s.+\swrote:\z/m
    DIVIDER = /\A(?:-{2,}\s*(?:Original Message|Forwarded message)\s*-{2,}|_{10,})\z/i
    HEADER_LINE = /\A\*?\p{L}[\p{L} -]{0,24}\s?:\*?\s/
    SIGNATURE = /\A--\s?\z/
    MOBILE_FOOTER = /\A(?:Sent from (?:my|Mail|Outlook|Yahoo)|Get Outlook for)\b/i
    TRAILING_NOISE = /\A(?:[-_=*]{5,})?\z/
    NBSP = "\u00a0"

    # Elements mail clients put quoted text, or the header block above it, in.
    HTML_QUOTES = 'blockquote, .gmail_quote, .gmail_extra, .gmail_signature, .moz-cite-prefix, ' \
                  '.yahoo_quoted, #divRplyFwdMsg, #appendonsend, style, script, head, title'
    HTML_BLOCKS = 'p, div, li, tr, h1, h2, h3, h4, h5, h6, pre, table'

    module_function

    # The new text in `mail` (a Mail::Message), stripped of quotes and
    # signatures. `addresses` are the ones the email being replied to was
    # from, used to find the attribution line.
    def text(mail, addresses: [])
      strip(raw_text(mail), addresses: addresses)
    end

    def strip(text, addresses: [])
      addresses = addresses.compact_blank.map { |address| address.to_s.downcase }
      lines = text.to_s.gsub(/\r\n?/, "\n").split("\n").map(&:rstrip)
      cut = lines.each_index.find { |index| quote_starts?(lines, index, addresses) }
      lines = lines.first(cut) if cut
      lines = lines.reject { |line| line.lstrip.start_with?('>') }
      lines.pop while lines.any? && (lines.last.strip.match?(TRAILING_NOISE) || lines.last.strip.match?(MOBILE_FOOTER))
      lines.join("\n").gsub(/\n{3,}/, "\n\n").strip
    end

    def raw_text(mail)
      if mail.multipart?
        if mail.text_part then decode(mail.text_part)
        elsif mail.html_part then html_to_text(decode(mail.html_part))
        else ''
        end
      elsif mail.mime_type == 'text/html'
        html_to_text(decode(mail))
      elsif mail.mime_type.nil? || mail.mime_type == 'text/plain'
        decode(mail)
      else
        ''
      end
    end

    def decode(part)
      string = part.decoded.to_s
      string = string.dup.force_encoding(Encoding::UTF_8) if string.encoding == Encoding::BINARY
      unless string.encoding == Encoding::UTF_8
        string = string.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      end
      string.scrub
    end

    def html_to_text(html)
      require 'nokogiri'
      document = Nokogiri::HTML(html)
      # Outlook puts the quoted message after these, as siblings rather than
      # inside them: everything from the marker on goes.
      document.css('#divRplyFwdMsg, #appendonsend').each do |marker|
        marker.xpath('following-sibling::node()').each(&:remove)
      end
      document.css(HTML_QUOTES).each(&:remove)
      document.css('br').each { |node| node.replace("\n") }
      document.css(HTML_BLOCKS).each { |node| node.add_next_sibling("\n") }
      document.text.tr(NBSP, ' ')
    end

    # Does the quoted part of the email begin at lines[index]?
    def quote_starts?(lines, index, addresses)
      line = lines[index].strip
      return true if line.match?(SIGNATURE) || line.match?(DIVIDER)
      return true if line.start_with?('On ') && (line.match?(ON_WROTE) || joined(lines, index).match?(ON_WROTE))

      attribution_starts?(lines, index, addresses)
    end

    # A line naming one of our addresses that ends an attribution (":" at
    # its end, or at the end of the next line when the client wrapped it) or
    # is a header line ("From: Support <chat@example.com>"). A client that
    # wraps the attribution before the address leaves its first half on the
    # line above: that line is where the quote starts, then.
    def attribution_starts?(lines, index, addresses)
      return false if addresses.empty?

      mentions = ->(i) { lines[i] && addresses.any? { |address| lines[i].downcase.include?(address) } }
      ends_attribution = ->(i) { lines[i].strip.end_with?(':') || joined(lines, i).end_with?(':') }

      if mentions.call(index)
        return lines[index].strip.match?(HEADER_LINE) || (ends_attribution.call(index) && !wrapped?(lines, index))
      end

      mentions.call(index + 1) && wrapped?(lines, index + 1) && ends_attribution.call(index + 1)
    end

    # Is lines[index] the second half of a line the client wrapped?
    def wrapped?(lines, index)
      return false if index.zero? || lines[index - 1].strip.empty?

      lines[index - 1].strip.end_with?('<') || lines[index].lstrip.start_with?('<')
    end

    def joined(lines, index)
      [lines[index], lines[index + 1]].compact.map(&:strip).join(' ').strip
    end
  end
end
