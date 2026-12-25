// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.nio.ByteBuffer

/**
 * One message of the Google Cast protocol: a small protobuf with a JSON payload, sent after its own length. Only the
 * text form is used; a TV sends nothing else to a remote control.
 */
data class CastMessage(val source: String, val destination: String, val namespace: String, val payload: String) {
    /** The message behind its big-endian length. */
    fun framed(): ByteArray {
        val body = ByteArrayOutputStream()
        // Protocol version 0 and payload type 0 (text) are required fields, so they are written although zero.
        body.write(VERSION shl 3); body.write(0)
        body.text(SOURCE, source); body.text(DESTINATION, destination); body.text(NAMESPACE, namespace)
        body.write(PAYLOAD_TYPE shl 3); body.write(0)
        body.text(PAYLOAD, payload)
        return ByteBuffer.allocate(4 + body.size()).putInt(body.size()).put(body.toByteArray()).array()
    }

    companion object {
        const val CONNECTION = "urn:x-cast:com.google.cast.tp.connection"
        const val HEARTBEAT = "urn:x-cast:com.google.cast.tp.heartbeat"
        const val RECEIVER = "urn:x-cast:com.google.cast.receiver"
        const val MEDIA = "urn:x-cast:com.google.cast.media"

        private const val VERSION = 1
        private const val SOURCE = 2
        private const val DESTINATION = 3
        private const val NAMESPACE = 4
        private const val PAYLOAD_TYPE = 5
        private const val PAYLOAD = 6
        /** Larger than any status a TV sends; past it the stream is not Cast. */
        private const val LIMIT = 1 shl 20

        /** Waits for the next message with text in it. Throws when the stream ends or can't be Cast. */
        fun read(input: DataInputStream): CastMessage {
            while (true) {
                val length = input.readInt()
                if (length !in 0..LIMIT) throw IOException("not Cast")
                val body = ByteArray(length)
                input.readFully(body)
                parse(body)?.let { return it }
            }
        }

        /** Reads a message without its length. Null when it is cut short or carries no text. */
        fun parse(body: ByteArray): CastMessage? {
            val texts = arrayOfNulls<String>(PAYLOAD + 1)
            val bytes = ByteBuffer.wrap(body)
            try {
                while (bytes.hasRemaining()) {
                    val key = bytes.varint()
                    val field = (key ushr 3).toInt()
                    when ((key and 7).toInt()) {
                        0 -> bytes.varint()
                        2 -> {
                            val length = bytes.varint()
                            if (length !in 0..bytes.remaining().toLong()) return null
                            val text = ByteArray(length.toInt()).also(bytes::get).decodeToString()
                            if (field in texts.indices) texts[field] = text
                        }
                        else -> return null
                    }
                }
            } catch (_: EOFException) { return null }
            return CastMessage(texts[SOURCE] ?: return null, texts[DESTINATION] ?: return null, texts[NAMESPACE] ?: return null, texts[PAYLOAD] ?: return null)
        }

        private fun ByteBuffer.varint(): Long {
            var value = 0L
            for (shift in 0 until 64 step 7) {
                if (!hasRemaining()) throw EOFException()
                val byte = get().toLong()
                value = value or ((byte and 0x7F) shl shift)
                if (byte and 0x80 == 0L) return value
            }
            throw EOFException()
        }

        private fun ByteArrayOutputStream.text(field: Int, text: String) {
            val bytes = text.encodeToByteArray()
            write(field shl 3 or 2)
            var length = bytes.size
            while (length >= 0x80) { write(length and 0x7F or 0x80); length = length ushr 7 }
            write(length)
            write(bytes)
        }
    }
}
