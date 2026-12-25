// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.transfer

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * What two devices of a home say to each other, sealed. Each makes a key for this one time, and both show six digits
 * worked out from the two keys. The receiver binds itself to its key before it sees the other's, so somebody between
 * the two has one chance in a million of showing the same digits on both screens.
 */
class SealedLink private constructor(private val input: DataInputStream, private val output: DataOutputStream, /** The same on both screens. */ val code: String, /** The other device. */ val name: String, private val key: SecretKeySpec, private val isReceiver: Boolean) {
    private var sent = 0L
    private var received = 0L

    /** Each side counts its own messages: none can be played again, nor sent back. */
    private fun nonce(fromReceiver: Boolean, count: Long) = ByteArray(12).also { it[0] = if (fromReceiver) 1 else 2; for (i in 0 until 8) it[4 + i] = (count shr (56 - 8 * i)).toByte() }
    private fun cipher(mode: Int, nonce: ByteArray) = Cipher.getInstance("AES/GCM/NoPadding").apply { init(mode, key, GCMParameterSpec(128, nonce)) }

    fun send(message: ByteArray) = output.frame(cipher(Cipher.ENCRYPT_MODE, nonce(isReceiver, sent++)).doFinal(message))
    /** Throws for a message that was changed on its way. */
    fun receive(): ByteArray {
        val sealed = input.frame(MAX_MESSAGE)
        return try { cipher(Cipher.DECRYPT_MODE, nonce(!isReceiver, received++)).doFinal(sealed) } catch (e: GeneralSecurityException) { throw IOException(e) }
    }

    companion object {
        private const val MAX_MESSAGE = 8 * 1024 * 1024
        private const val MAX_HELLO = 1024
        private val HELLO = "tribune-transfer-1".toByteArray()

        private fun DataOutputStream.frame(bytes: ByteArray) { writeInt(bytes.size); write(bytes); flush() }
        private fun DataInputStream.frame(limit: Int): ByteArray { val size = readInt(); if (size !in 0..limit) throw IOException("size"); return ByteArray(size).also(::readFully) }
        private fun hash(vararg parts: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").run { for (part in parts) { update(byteArrayOf((part.size shr 8).toByte(), part.size.toByte())); update(part) }; digest() }
        private fun keys(): KeyPair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        private fun random() = ByteArray(32).also(SecureRandom()::nextBytes)

        /** The device that takes the settings: it is connected to. */
        fun receiver(from: InputStream, to: OutputStream, name: String): SealedLink {
            val input = DataInputStream(from); val output = DataOutputStream(to)
            val mine = keys(); val secret = random()
            output.frame(HELLO); output.frame(name.take(100).toByteArray())
            output.frame(hash(HELLO, mine.public.encoded, secret))
            if (!input.frame(MAX_HELLO).contentEquals(HELLO)) throw IOException("hello")
            val other = input.frame(MAX_HELLO).decodeToString()
            val theirs = input.frame(MAX_HELLO); val theirSecret = input.frame(MAX_HELLO)
            output.frame(mine.public.encoded); output.frame(secret)
            return link(input, output, mine, theirs, hash(HELLO, mine.public.encoded, theirs, secret, theirSecret), other, true)
        }

        /** The device that gives them. */
        fun sender(from: InputStream, to: OutputStream, name: String): SealedLink {
            val input = DataInputStream(from); val output = DataOutputStream(to)
            if (!input.frame(MAX_HELLO).contentEquals(HELLO)) throw IOException("hello")
            val other = input.frame(MAX_HELLO).decodeToString()
            val promise = input.frame(MAX_HELLO)
            val mine = keys(); val secret = random()
            output.frame(HELLO); output.frame(name.take(100).toByteArray()); output.frame(mine.public.encoded); output.frame(secret)
            val theirs = input.frame(MAX_HELLO); val theirSecret = input.frame(MAX_HELLO)
            if (!MessageDigest.isEqual(promise, hash(HELLO, theirs, theirSecret))) throw IOException("promise")
            return link(input, output, mine, theirs, hash(HELLO, theirs, mine.public.encoded, theirSecret, secret), other, false)
        }

        private fun link(input: DataInputStream, output: DataOutputStream, mine: KeyPair, theirs: ByteArray, said: ByteArray, name: String, isReceiver: Boolean): SealedLink {
            val shared = try {
                KeyAgreement.getInstance("ECDH").run { init(mine.private); doPhase(KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(theirs)), true); generateSecret() }
            } catch (e: GeneralSecurityException) { throw IOException(e) }
            val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(shared, "HmacSHA256")) }
            val number = said.take(8).fold(0L) { sum, byte -> (sum shl 8) or (byte.toLong() and 0xff) }.toULong() % 1_000_000uL
            return SealedLink(input, output, number.toString().padStart(6, '0'), name, SecretKeySpec(mac.doFinal(said), "AES"), isReceiver)
        }
    }
}
